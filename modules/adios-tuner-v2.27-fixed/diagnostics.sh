#!/system/bin/sh
# Collect a bounded, on-demand snapshot without changing kernel settings.
MODDIR=${0%/*}
DOWNLOAD=/storage/emulated/0/Download
PROC=/proc
SYS=/sys
VENDOR_KMSG=/data/vendor/diag/last_kmsg
PSTORE_BACKUP=/data/adb/adios_tuner_v29_pstore/current
BOOTLOG=/data/adb/adios_tuner_v29_boot.log
ACTIONLOG=/storage/emulated/0/Android/adios_tuner/action.log

section() { printf '\n--- %s ---\n' "$1"; }
readable_file() { [ -f "$1" ] && [ -r "$1" ] && [ ! -L "$1" ]; }

read_log() {
    readable_file "$1" || return 1
    section "$1"
    if [ "$2" = head ]; then
        head -c "$3" "$1" 2>/dev/null
    else
        tail -c "$3" "$1" 2>/dev/null
    fi
}

previous_boot() {
    section '上次启动的内核日志'
    count=0
    if [ -d "$PSTORE_BACKUP" ] && [ ! -L "$PSTORE_BACKUP" ]; then
        read_log "$PSTORE_BACKUP/capture-info.txt" head 4096 || :
        for record in "$PSTORE_BACKUP"/pstore_* \
            "$PSTORE_BACKUP"/vendor_last_kmsg "$PSTORE_BACKUP"/proc_last_kmsg; do
            if read_log "$record" tail 65536; then
                count=$((count + 1))
            fi
        done
    fi
    live_count=0
    for record in "$SYS"/fs/pstore/dmesg-* "$SYS"/fs/pstore/console-*; do
        [ -f "$record" ] || continue
        [ -f "$PSTORE_BACKUP/pstore_${record##*/}" ] && continue
        if read_log "$record" tail 65536; then
            live_count=$((live_count + 1))
            count=$((count + 1))
            [ "$live_count" -lt 5 ] || break
        fi
    done
    if [ ! -f "$PSTORE_BACKUP/vendor_last_kmsg" ]; then
        if read_log "$VENDOR_KMSG" tail 65536; then
            count=$((count + 1))
        fi
    fi
    if [ ! -f "$PSTORE_BACKUP/proc_last_kmsg" ]; then
        if read_log "$PROC/last_kmsg" tail 65536; then
            count=$((count + 1))
        fi
    fi
    printf '\n读取到 %s 个日志来源。\n' "$count"
    [ "$count" -gt 0 ] || printf '当前系统没有保留可读取的上次内核日志。\n'
}

report_body() {
    printf 'Onyx 内核诊断报告\n'
    date '+%Y-%m-%d %H:%M:%S %z'
    cat "$PROC/version" 2>/dev/null
    section '本次启动状态'
    sh "$MODDIR/onyx.sh" status 2>/dev/null
    if [ -r "$PROC/uptime" ]; then
        printf 'uptime='; cat "$PROC/uptime"
    fi
    section '本次启动的风驰与挂起事件'
    dmesg 2>/dev/null |
        grep -Ei 'onyx_hmbird:|hmbird_sched|PM: suspend |suspend deferred|soft lockup|hard LOCKUP|hung task|blocked for more than|rcu.*stall' |
        tail -n 160 | tail -c 32768
    previous_boot
    section '模块日志'
    for record in "$BOOTLOG" "$ACTIONLOG" \
        "$MODDIR/.hmbird-service/heartbeat.prev.log" "$MODDIR/.hmbird-service/heartbeat.log"; do
        read_log "$record" tail 16384 || :
    done
    printf '\n--- 诊断结束 ---\n'
}

umask 077
tmp=
if [ -d "$DOWNLOAD" ] && [ ! -L "$DOWNLOAD" ]; then
    tmp=$(mktemp "$DOWNLOAD/.onyx-report.XXXXXXXX" 2>/dev/null)
fi
if [ -z "$tmp" ]; then
    private="$MODDIR/reports"
    if [ ! -L "$private" ] && mkdir -p "$private"; then
        tmp=$(mktemp "$private/.onyx-report.XXXXXXXX" 2>/dev/null)
    fi
fi
[ -n "$tmp" ] || { echo '无法创建诊断报告，请检查存储空间。' >&2; exit 1; }
trap '[ -z "$tmp" ] || rm -f "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
report="${tmp%/*}/Onyx-$(date +%Y%m%d-%H%M%S)-${tmp##*.}.txt"
if ! report_body > "$tmp" || ! mv "$tmp" "$report"; then
    echo '诊断报告保存失败，请检查存储空间。' >&2
    exit 1
fi
tmp=
printf 'report_path=%s\n' "$report"

