# Sourced by apply.sh. The boot service owns heartbeat requests for this boot.
HMBIRD_PROC=/proc/hmbird_sched
HMBIRD_RUNTIME=$MODDIR/.hmbird-service
HMBIRD_BOOT_ID=/proc/sys/kernel/random/boot_id
HMBIRD_UPTIME=/proc/uptime
HMBIRD_VERSION=/proc/version
HMBIRD_CONF=/data/adb/adios_tuner_hmbird.conf
HMBIRD_ONYX_PREFS=/data/adb/adios_tuner_onyx.conf
. "$MODDIR/lock-helper.sh"

hmbird_read_state() {
    hmbird_state=missing
    [ -e "$HMBIRD_PROC/scx_enable" ] || return 0
    read_node "$HMBIRD_PROC/scx_enable"
    case "$value" in
        0|1) hmbird_state=$value ;;
        '') hmbird_state=unreadable ;;
        *) hmbird_state=unknown ;;
    esac
}

hmbird_read_heartbeat() {
    hmbird_heartbeat=missing
    [ -e "$HMBIRD_PROC/heartbeat_enable" ] && [ -e "$HMBIRD_PROC/heartbeat" ] || return 0
    read_node "$HMBIRD_PROC/heartbeat_enable"
    case "$value" in
        0) hmbird_heartbeat=disabled ;;
        1) hmbird_heartbeat=enabled
           [ -w "$HMBIRD_PROC/heartbeat" ] || hmbird_heartbeat=unavailable ;;
        *) hmbird_heartbeat=unavailable ;;
    esac
}

hmbird_find_flock() {
    hmbird_busybox=
    if command -v flock >/dev/null 2>&1; then return 0; fi
    if command -v toybox >/dev/null 2>&1 &&
       toybox 2>/dev/null | grep -Eq '(^|[[:space:]])flock([[:space:]]|$)'; then
        hmbird_busybox=toybox
        return 0
    fi
    for candidate in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
        if [ -x "$candidate" ] && "$candidate" --list | grep -qx flock; then
            hmbird_busybox=$candidate
            return 0
        fi
    done
    return 1
}

hmbird_try_lock() {
    # Android sh can mark the shell's private descriptors close-on-exec.
    # Duplicate the open file onto stdin for flock and keep the original in sh.
    if hmbird_lock_output=$(
        if [ -n "$hmbird_busybox" ]; then
            LC_ALL=C "$hmbird_busybox" flock -n 0
        else
            LC_ALL=C flock -n 0
        fi 2>&1 <&"$1"
    ); then
        return 0
    else
        hmbird_flock_status=$?
    fi
    # BusyBox and Toybox use a silent exit 1 for nonblocking contention.
    if [ "$hmbird_flock_status" = 1 ]; then
        case "$hmbird_lock_output" in
            ''|*'Resource temporarily unavailable'*|*'Operation would block'*) return 1 ;;
        esac
    fi
    [ -z "$hmbird_lock_output" ] || printf '%s\n' "$hmbird_lock_output" >&2
    return 2
}

hmbird_probe_lock() (
    if ! hmbird_find_flock; then
        adios_fallback_probe "$1"
        exit $?
    fi
    [ -f "$1" ] || exit 0
    exec 7<>"$1" || exit 2
    hmbird_try_lock 7
)

hmbird_lock_control() {
    mkdir -p "$HMBIRD_RUNTIME" || return 1
    if ! hmbird_find_flock; then
        adios_fallback_lock "$HMBIRD_RUNTIME/control.lock"
        return $?
    fi
    exec 9<>"$HMBIRD_RUNTIME/control.lock" || return 1
    hmbird_lock_status=0
    hmbird_try_lock 9 || hmbird_lock_status=$?
    case "$hmbird_lock_status" in
        0) return 0 ;;
        1) echo '另一个风驰操作正在执行，请刷新后重试。' >&2 ;;
        *) echo '无法获取风驰控制锁。' >&2 ;;
    esac
    return 1
}

hmbird_module_active() {
    [ -f "$MODDIR/hmbird.sh" ] && [ ! -e "$MODDIR/disable" ] && [ ! -e "$MODDIR/remove" ]
}

hmbird_clock() {
    IFS=' ' read -r hmbird_uptime hmbird_idle < "$HMBIRD_UPTIME" || return 1
    case "$hmbird_uptime" in *.*) ;; *) return 1 ;; esac
    hmbird_seconds=${hmbird_uptime%.*}
    hmbird_fraction=${hmbird_uptime#*.}
    case "$hmbird_seconds" in ''|*[!0-9]*) return 1 ;; esac
    case "$hmbird_fraction" in [0-9][0-9]) ;; *) return 1 ;; esac
    hmbird_now=$((hmbird_seconds * 100 + 1$hmbird_fraction - 100))
}

hmbird_service_available() {
    hmbird_module_active || return 1
    read_node "$HMBIRD_BOOT_ID"
    hmbird_current_boot=$value
    [ -n "$hmbird_current_boot" ] || return 1
    read_node "$HMBIRD_RUNTIME/worker"
    case "$value" in
        "$hmbird_current_boot":*) hmbird_worker_id=$value ;;
        *) return 1 ;;
    esac
    hmbird_probe_status=0
    hmbird_probe_lock "$HMBIRD_RUNTIME/service.lock" || hmbird_probe_status=$?
    [ "$hmbird_probe_status" = 1 ]
}

hmbird_feeder_ready() {
    hmbird_feed_age=
    read_node "$HMBIRD_RUNTIME/request"
    hmbird_request=$value
    case "$hmbird_request" in "$hmbird_worker_id":*) ;; *) return 1 ;; esac
    read_node "$HMBIRD_RUNTIME/ready"
    [ "${value% *}" = "$hmbird_request" ] || return 1
    hmbird_sample=${value##* }
    case "$hmbird_sample" in ''|0[0-9]*|*[!0-9]*) return 1 ;; esac
    hmbird_clock || return 1
    hmbird_age_cs=$((hmbird_now - hmbird_sample))
    [ "$hmbird_age_cs" -ge 0 ] || return 1
    hmbird_feed_age=$((hmbird_age_cs / 100))
    [ "$hmbird_age_cs" -lt 250 ]
}

hmbird_stop_feeder() {
    rm -f "$HMBIRD_RUNTIME/request"
}

hmbird_note() {
    if [ "$hmbird_notes" -ge 128 ]; then
        mv -f "$HMBIRD_RUNTIME/heartbeat.log" "$HMBIRD_RUNTIME/heartbeat.prev.log" || :
        hmbird_notes=0
    fi
    printf '[uptime=%s] %s\n' "${hmbird_uptime:-unknown}" "$*" >> "$HMBIRD_RUNTIME/heartbeat.log" || :
    hmbird_notes=$((hmbird_notes + 1))
}

hmbird_disable_is_deferred() {
    read_node "$HMBIRD_VERSION"
    # Build numbers change without a release change. Match the combined
    # kernel's runtime banner, and avoid writing off if it cannot be identified.
    case "$value" in
        'Linux version '*' (gki@gki-bore411-adios4-hmbird) '*) return 0 ;;
        'Linux version '*) return 1 ;;
        *) return 0 ;;
    esac
}

hmbird_write_off() {
    hmbird_disable_is_deferred && return 1
    write_checked "$HMBIRD_PROC/scx_enable" 0
}

hmbird_boot_unlocked() {
    # CE availability is for Android's owner (user 0), not just boot completion.
    hmbird_boot_completed=$(getprop sys.boot_completed 2>/dev/null) &&
        [ "$hmbird_boot_completed" = 1 ] &&
        hmbird_ce_available=$(getprop sys.user.0.ce_available 2>/dev/null) &&
        [ "$hmbird_ce_available" = true ]
}

hmbird_rollback_unprotected() (
    if ! hmbird_find_flock; then
        adios_fallback_lock "$HMBIRD_RUNTIME/control.lock" || exit 1
        read_node "$HMBIRD_RUNTIME/request"
        [ "$value" = "$1" ] || exit 0
        hmbird_read_state
        [ "$hmbird_state" = 1 ] || exit 0
        hmbird_read_heartbeat
        [ "$hmbird_heartbeat" = disabled ] || exit 0
        hmbird_write_off || exit 1
        hmbird_stop_feeder
        exit 0
    fi
    exec 9<>"$HMBIRD_RUNTIME/control.lock" || exit 1
    hmbird_try_lock 9 || exit 1
    read_node "$HMBIRD_RUNTIME/request"
    [ "$value" = "$1" ] || exit 0
    hmbird_read_state
    [ "$hmbird_state" = 1 ] || exit 0
    hmbird_read_heartbeat
    [ "$hmbird_heartbeat" = disabled ] || exit 0
    hmbird_write_off || exit 1
    hmbird_stop_feeder
)

hmbird_feed() {
    hmbird_token=$1
    hmbird_seen_on=0
    hmbird_last_pulse=
    hmbird_last_report=
    hmbird_feed_end=module_inactive
    while hmbird_module_active; do
        read_node "$HMBIRD_RUNTIME/request"
        hmbird_feed_end=request_changed
        [ "$value" = "$hmbird_token" ] || break
        hmbird_read_state
        if [ "$hmbird_state:$hmbird_seen_on" = 0:0 ]; then
            hmbird_probe_status=0
            hmbird_probe_lock "$HMBIRD_RUNTIME/control.lock" || hmbird_probe_status=$?
            case "$hmbird_probe_status" in
                0)
                    hmbird_read_state
                    hmbird_feed_end=enable_not_observed
                    [ "$hmbird_state" = 1 ] || break ;;
                1) ;;
                *) hmbird_feed_end=control_lock_error; break ;;
            esac
        fi
        case "$hmbird_state:$hmbird_seen_on" in
            1:*) hmbird_seen_on=1 ;;
            0:0) ;; # The enable request can still be switching tasks.
            0:1) hmbird_feed_end=kernel_state_off; break ;;
            *) hmbird_feed_end="state_$hmbird_state"; break ;;
        esac
        hmbird_read_heartbeat
        hmbird_feed_end="heartbeat_$hmbird_heartbeat"
        [ "$hmbird_heartbeat" = enabled ] || break
        hmbird_feed_end=heartbeat_write_failed
        printf '1\n' > "$HMBIRD_PROC/heartbeat" || break
        hmbird_feed_end=clock_read_failed
        hmbird_clock || break
        if [ -n "$hmbird_last_pulse" ] && [ "$((hmbird_now - hmbird_last_pulse))" -ge 150 ]; then
            hmbird_note "heartbeat_gap_cs=$((hmbird_now - hmbird_last_pulse)) token=$hmbird_token"
        fi
        hmbird_last_pulse=$hmbird_now
        if [ -z "$hmbird_last_report" ] || [ "$((hmbird_now - hmbird_last_report))" -ge 100 ]; then
            if printf '%s %s\n' "$hmbird_token" "$hmbird_now" > "$HMBIRD_RUNTIME/ready.tmp" &&
               mv -f "$HMBIRD_RUNTIME/ready.tmp" "$HMBIRD_RUNTIME/ready"; then
                [ -n "$hmbird_last_report" ] || hmbird_note "heartbeat_started token=$hmbird_token"
                hmbird_last_report=$hmbird_now
            else
                hmbird_feed_end=heartbeat_status_write_failed
                [ -n "$hmbird_last_report" ] || break
            fi
        fi
        hmbird_feed_end=sleep_failed
        sleep 0.5 || break
        hmbird_feed_end=module_inactive
    done
    rm -f "$HMBIRD_RUNTIME/ready"
    hmbird_clock || :
    hmbird_note "heartbeat_stopped reason=$hmbird_feed_end last_pulse_cs=${hmbird_last_pulse:-none} token=$hmbird_token"
}

hmbird_handle_feed_stop() {
    case "$hmbird_feed_end" in
        heartbeat_*|clock_read_failed) ;;
        *) return 0 ;;
    esac
    if hmbird_disable_is_deferred; then
        # Keep the current request. Resume it if protection comes back while still on.
        hmbird_read_state
        hmbird_read_heartbeat
        if [ "$hmbird_state:$hmbird_heartbeat" = 1:enabled ]; then
            hmbird_feed "$hmbird_last_request"
        elif [ "$hmbird_state" = 0 ]; then
            hmbird_feed_end=kernel_state_off
        fi
    elif [ "$hmbird_feed_end" = heartbeat_disabled ]; then
        if hmbird_rollback_unprotected "$hmbird_last_request"; then
            hmbird_feed_end=handled
        fi
    fi
}

hmbird_service() (
    umask 077
    hmbird_module_active && [ -e "$HMBIRD_PROC/scx_enable" ] || exit 0
    read_node "$HMBIRD_BOOT_ID"
    [ -n "$value" ] || exit 1
    hmbird_service_boot_id=$value
    hmbird_clock || exit 1
    hmbird_daemon_id=$hmbird_service_boot_id:$$:$hmbird_now
    mkdir -p "$HMBIRD_RUNTIME" || exit 1
    if hmbird_find_flock; then
        exec 8<>"$HMBIRD_RUNTIME/service.lock" || exit 1
        hmbird_try_lock 8 || exit 1
    else
        adios_fallback_lock "$HMBIRD_RUNTIME/service.lock" || {
            echo '风驰心跳服务已有实例运行。' >&2
            exit 1
        }
    fi
    hmbird_stop_feeder && rm -f "$HMBIRD_RUNTIME/ready" || exit 1
    if [ -f "$HMBIRD_RUNTIME/heartbeat.log" ]; then
        mv -f "$HMBIRD_RUNTIME/heartbeat.log" "$HMBIRD_RUNTIME/heartbeat.prev.log" || exit 1
    fi
    hmbird_notes=0
    hmbird_clock || exit 1
    hmbird_note "service_started id=$hmbird_daemon_id"
    printf '%s\n' "$hmbird_daemon_id" > "$HMBIRD_RUNTIME/worker" || exit 1
    # Keep the kernel's boot default. Feed only on explicit module requests.
    hmbird_last_request=
    hmbird_autostart_attempts=0
    while hmbird_module_active; do
        if [ "$hmbird_autostart_attempts" -lt 3 ] && hmbird_boot_unlocked &&
            grep -qx 'autostart=autostart 1' "$HMBIRD_ONYX_PREFS" 2>/dev/null; then
            hmbird_read_state
            if [ "$hmbird_state" = 0 ]; then
                hmbird_autostart_attempts=$((hmbird_autostart_attempts + 1))
            # The parent keeps serving heartbeat requests while the normal
            # switch command waits for its feeder acknowledgement.
                (
                    exec 8>&-
                    sh "$MODDIR/apply.sh" hmbird on
                ) &
            else
                hmbird_autostart_attempts=3
            fi
        fi
        read_node "$HMBIRD_RUNTIME/request"
        case "$value" in
            "$hmbird_daemon_id":*)
                if [ "$value" != "$hmbird_last_request" ]; then
                    hmbird_last_request=$value
                    hmbird_feed "$hmbird_last_request"
                else
                    hmbird_handle_feed_stop
                fi ;;
        esac
        sleep 1 || break
    done
    hmbird_clock || :
    hmbird_note 'service_stopped'
)

hmbird_request_feeder() {
    hmbird_clock || return 1
    printf '%s:%s:%s\n' "$hmbird_worker_id" "$$" "$hmbird_now" > "$HMBIRD_RUNTIME/request.tmp" &&
        mv -f "$HMBIRD_RUNTIME/request.tmp" "$HMBIRD_RUNTIME/request"
}

hmbird_start_feeder() {
    hmbird_request_feeder || return 1
    for attempt in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        if hmbird_feeder_ready; then return 0; fi
        sleep 0.2 || break
    done
    hmbird_stop_feeder
    return 1
}

hmbird_valid_yield() {
    case "$1:$2" in [01]:30|[01]:60|[01]:90|[01]:120) ;; *) return 1 ;; esac
    case "$3" in [1-9]|1[0-9]|20) return 0 ;; *) return 1 ;; esac
}

hmbird_valid_misfit() {
    case "$1" in ''|0*|*[!0-9]*) return 1 ;; esac
    [ "${#1}" -le 4 ] && [ "$1" -le 1024 ]
}

hmbird_load_prefs() {
    hmbird_preempt_saved=
    hmbird_yield_saved=
    hmbird_misfit_saved=
    [ -r "$HMBIRD_CONF" ] || return 0
    # Legacy AUTO entries have no effect. Preserve the tuning file as-is.
    while IFS='=' read -r key setting; do
        case "$key:$setting" in
            PREEMPT:0|PREEMPT:1) hmbird_preempt_saved=$setting ;;
            YIELD:*)
                yield_tail=${setting#* }
                if hmbird_valid_yield "${setting%% *}" "${yield_tail%% *}" "${yield_tail#* }"; then
                    hmbird_yield_saved=$setting
                fi ;;
            MISFIT:*)
                if hmbird_valid_misfit "$setting"; then hmbird_misfit_saved=$setting; fi ;;
        esac
    done < "$HMBIRD_CONF"
}

hmbird_save_pref() (
    CONF=$HMBIRD_CONF
    save "$@"
)

hmbird_read_yield() {
    hmbird_yield=
    read_node "$HMBIRD_PROC/yield_opt"
    case "$value" in
        'yield_opt:{"enable":'*'; "frame_per_sec":'*'; "headroom":'*'}')
            hmbird_yield_fields=${value#'yield_opt:{"enable":'}
            hmbird_yield_enable=${hmbird_yield_fields%%'; "frame_per_sec":'*}
            hmbird_yield_fields=${hmbird_yield_fields#*'; "frame_per_sec":'}
            hmbird_yield_fps=${hmbird_yield_fields%%'; "headroom":'*}
            hmbird_yield_room=${hmbird_yield_fields#*'; "headroom":'}
            hmbird_yield_room=${hmbird_yield_room%'}'}
            if hmbird_valid_yield "$hmbird_yield_enable" "$hmbird_yield_fps" "$hmbird_yield_room"; then
                hmbird_yield="$hmbird_yield_enable $hmbird_yield_fps $hmbird_yield_room"
            fi ;;
    esac
}

hmbird_apply_tuning() {
    case "$1" in
        preempt)
            read_node "$HMBIRD_PROC/hmbird_preempt_policy"
            case "$value" in 0|1) ;; *) echo '抢占策略接口不可用。' >&2; return 1 ;; esac
            write_checked "$HMBIRD_PROC/hmbird_preempt_policy" "$2" ;;
        yield)
            hmbird_read_yield
            [ -n "$hmbird_yield" ] && [ -w "$HMBIRD_PROC/yield_opt" ] || { echo '让步优化接口不可用。' >&2; return 1; }
            [ "$hmbird_yield" != "$2" ] || return 0
            printf '%s\n' "$2" > "$HMBIRD_PROC/yield_opt" || return 1
            hmbird_read_yield
            [ "$hmbird_yield" = "$2" ] || { echo '让步优化回读与目标不一致。' >&2; return 1; } ;;
        misfit)
            read_node "$HMBIRD_PROC/misfit_ds"
            hmbird_valid_misfit "$value" || { echo '任务负载阈值接口不可用。' >&2; return 1; }
            write_checked "$HMBIRD_PROC/misfit_ds" "$2" ;;
    esac
}

hmbird_restore_tuning() {
    hmbird_load_prefs
    if [ -n "$hmbird_preempt_saved" ]; then
        hmbird_apply_tuning preempt "$hmbird_preempt_saved" || echo '风驰抢占策略恢复失败。' >&2
    fi
    if [ -n "$hmbird_yield_saved" ]; then
        hmbird_apply_tuning yield "$hmbird_yield_saved" || echo '风驰让步优化恢复失败。' >&2
    fi
    if [ -n "$hmbird_misfit_saved" ]; then
        hmbird_apply_tuning misfit "$hmbird_misfit_saved" || echo '风驰任务负载阈值恢复失败。' >&2
    fi
}

hmbird_status() (
    hmbird_read_state
    hmbird_read_heartbeat
    emit hmbird "$hmbird_state"
    emit hmbird_heartbeat "$hmbird_heartbeat"
    emit hmbird_boot_policy off
    if hmbird_disable_is_deferred; then
        emit hmbird_disable_mode next-boot
    else
        emit hmbird_disable_mode immediate
    fi
    if [ -w "$HMBIRD_PROC/scx_enable" ]; then
        emit hmbird_switch_writable 1
    else
        emit hmbird_switch_writable 0
    fi
    hmbird_service_ready=0
    hmbird_managed=0
    hmbird_feed_age=
    if [ "$hmbird_state" = 0 ] || [ "$hmbird_state" = 1 ]; then
        if hmbird_service_available 2>/dev/null; then
            hmbird_service_ready=1
            if [ "$hmbird_state:$hmbird_heartbeat" = 1:enabled ] && hmbird_feeder_ready; then
                hmbird_managed=1
            fi
        fi
    fi
    emit hmbird_service_ready "$hmbird_service_ready"
    emit hmbird_managed "$hmbird_managed"
    emit hmbird_feed_age "$hmbird_feed_age"
    hmbird_load_prefs
    emit hmbird_preempt_saved "$hmbird_preempt_saved"
    emit hmbird_yield_saved "$hmbird_yield_saved"
    emit hmbird_misfit_saved "$hmbird_misfit_saved"
    read_node "$HMBIRD_PROC/hmbird_preempt_policy"
    case "$value" in
        0|1) emit hmbird_preempt "$value" ;;
        *) emit hmbird_preempt '' ;;
    esac
    if [ -w "$HMBIRD_PROC/hmbird_preempt_policy" ]; then
        emit hmbird_preempt_writable 1
    else
        emit hmbird_preempt_writable 0
    fi
    hmbird_read_yield
    emit hmbird_yield "$hmbird_yield"
    if [ -w "$HMBIRD_PROC/yield_opt" ]; then
        emit hmbird_yield_writable 1
    else
        emit hmbird_yield_writable 0
    fi
    read_node "$HMBIRD_PROC/misfit_ds"
    if hmbird_valid_misfit "$value"; then
        emit hmbird_misfit "$value"
        if [ -w "$HMBIRD_PROC/misfit_ds" ]; then
            emit hmbird_misfit_writable 1
        else
            emit hmbird_misfit_writable 0
        fi
    else
        emit hmbird_misfit ''
        emit hmbird_misfit_writable 0
    fi
)

hmbird_switch() {
    if [ "$1" = 0 ] && hmbird_disable_is_deferred; then
        if [ "$hmbird_state" = 0 ]; then
            echo '风驰已关闭。'
        else
            echo '请重启以关闭风驰。模块会继续为本次运行中由它开启的风驰喂心跳。'
        fi
        return 0
    fi
    if [ "$1" = "$hmbird_state" ]; then
        if [ "$1" = 0 ]; then hmbird_stop_feeder || return 1; fi
        echo '风驰已处于目标状态。'
        return 0
    fi
    [ -w "$HMBIRD_PROC/scx_enable" ] || { echo '风驰开关不可写。' >&2; return 1; }
    if [ "$1" = 1 ]; then
        hmbird_boot_unlocked || { echo '请等 Android 启动完成并解锁机主用户。' >&2; return 1; }
        hmbird_read_heartbeat
        [ "$hmbird_heartbeat" = enabled ] || { echo '需要可用的风驰心跳保护。' >&2; return 1; }
        if ! hmbird_service_available; then
            echo '风驰心跳服务未就绪。覆盖安装后请重启并使用支持风驰的内核启动。' >&2
            return 1
        fi
        hmbird_restore_tuning
        hmbird_start_feeder || { echo '未收到风驰心跳服务的回应，请查看日志。' >&2; return 1; }
        if ! write_checked "$HMBIRD_PROC/scx_enable" 1; then
            hmbird_read_state
            if [ "$hmbird_state" = 0 ] || ! hmbird_disable_is_deferred; then
                hmbird_stop_feeder
            fi
            echo '开启风驰失败，请刷新读取实际状态。' >&2
            return 1
        fi
        hmbird_read_heartbeat
        hmbird_start_confirmed=1
        if [ "$hmbird_heartbeat" != enabled ] || ! hmbird_service_available || ! hmbird_feeder_ready; then
            hmbird_start_confirmed=0
        fi
        if [ "$hmbird_start_confirmed" = 0 ]; then
            if ! hmbird_disable_is_deferred && { hmbird_write_off || [ "$hmbird_heartbeat" != disabled ]; }; then
                hmbird_stop_feeder
            fi
            echo '开启后未确认风驰心跳，请刷新状态并查看日志。' >&2
            return 1
        fi
        echo '风驰已开启，模块服务正在喂心跳。'
    else
        if ! hmbird_write_off; then
            hmbird_read_state
            [ "$hmbird_state" = 0 ] || { echo '关闭风驰失败，请刷新读取实际状态。' >&2; return 1; }
        fi
        hmbird_stop_feeder || return 1
        echo '风驰已关闭。'
    fi
    log_action HMBIRD "$1"
}

hmbird_action() (
    case "$1:$#" in
        on:1|off:1) ;;
        auto:2) echo '本版本开机默认关闭风驰，仅支持手动开启。' >&2; exit 2 ;;
        preempt:2) case "$2" in 0|1) ;; *) echo '无效的抢占策略。' >&2; exit 2 ;; esac ;;
        yield:4) hmbird_valid_yield "$2" "$3" "$4" || { echo '无效的让步优化参数。' >&2; exit 2; } ;;
        misfit:2) hmbird_valid_misfit "$2" || { echo '任务负载阈值必须是 1–1024 的整数。' >&2; exit 2; } ;;
        *) echo '不支持的风驰操作。' >&2; exit 2 ;;
    esac
    hmbird_read_state
    case "$hmbird_state" in 0|1) ;; *) echo '风驰运行接口缺失或不可读。' >&2; exit 1 ;; esac
    umask 077
    hmbird_lock_control || exit 1
    hmbird_read_state
    case "$hmbird_state" in 0|1) ;; *) echo '风驰运行接口已不可用。' >&2; exit 1 ;; esac
    case "$1" in
        on) hmbird_switch 1 ;;
        off)
            if grep -qx 'autostart=autostart 1' "$HMBIRD_ONYX_PREFS" 2>/dev/null; then
                sh "$MODDIR/onyx.sh" autostart 0 || exit 1
            fi
            hmbird_switch 0 ;;
        preempt|yield|misfit)
            [ "$hmbird_state" = 1 ] || { echo '请先开启风驰。' >&2; exit 1; }
            case "$1" in
                preempt) tune_key=PREEMPT; tune_value=$2 ;;
                yield) tune_key=YIELD; tune_value="$2 $3 $4" ;;
                misfit) tune_key=MISFIT; tune_value=$2 ;;
            esac
            hmbird_apply_tuning "$1" "$tune_value" || exit 1
            hmbird_save_pref "$tune_key" "$tune_value" || { echo '当前风驰调教已应用，保存失败。' >&2; exit 1; }
            log_action "HMBIRD_$tune_key" "$tune_value"
            echo '风驰调教已应用并保存。' ;;
    esac
)

