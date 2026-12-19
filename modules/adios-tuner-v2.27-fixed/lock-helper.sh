#!/system/bin/sh

# Android-compatible flock lookup and a directory-lock fallback.
hmbird_fallback_lock() {
    hmbird_fallback_lock_dir=$1.d
    mkdir -p "${hmbird_fallback_lock_dir%/*}" 2>/dev/null || return 2
    if [ -d "$hmbird_fallback_lock_dir" ]; then
        hmbird_fallback_owner=$(cat "$hmbird_fallback_lock_dir/pid" 2>/dev/null)
        case "$hmbird_fallback_owner" in
            ''|*[!0-9]*) return 1 ;;
            *) kill -0 "$hmbird_fallback_owner" 2>/dev/null && return 1 ;;
        esac
        rm -f "$hmbird_fallback_lock_dir/pid" 2>/dev/null || return 1
        rmdir "$hmbird_fallback_lock_dir" 2>/dev/null || return 1
    fi
    mkdir "$hmbird_fallback_lock_dir" 2>/dev/null || return 1
    printf '%s\n' "$$" > "$hmbird_fallback_lock_dir/pid" || {
        rm -f "$hmbird_fallback_lock_dir/pid" 2>/dev/null
        rmdir "$hmbird_fallback_lock_dir" 2>/dev/null
        return 2
    }
    hmbird_fallback_lock_active=1
    trap 'hmbird_fallback_release' EXIT HUP INT TERM
    return 0
}

hmbird_fallback_release() {
    [ "${hmbird_fallback_lock_active:-0}" = 1 ] || return 0
    rm -f "$hmbird_fallback_lock_dir/pid" 2>/dev/null
    rmdir "$hmbird_fallback_lock_dir" 2>/dev/null
    hmbird_fallback_lock_active=0
}

hmbird_fallback_probe() {
    hmbird_fallback_probe_dir=$1.d
    [ -d "$hmbird_fallback_probe_dir" ] || return 0
    hmbird_fallback_owner=$(cat "$hmbird_fallback_probe_dir/pid" 2>/dev/null)
    case "$hmbird_fallback_owner" in
        ''|*[!0-9]*) return 1 ;;
        *) kill -0 "$hmbird_fallback_owner" 2>/dev/null && return 1 ;;
    esac
    rm -f "$hmbird_fallback_probe_dir/pid" 2>/dev/null || return 1
    rmdir "$hmbird_fallback_probe_dir" 2>/dev/null || return 1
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
    if [ "$hmbird_flock_status" = 1 ]; then
        case "$hmbird_lock_output" in
            ''|*'Resource temporarily unavailable'*|*'Operation would block'*) return 1 ;;
        esac
    fi
    [ -z "$hmbird_lock_output" ] || printf '%s\n' "$hmbird_lock_output" >&2
    return 2
}

hmbird_probe_lock() (
    if hmbird_find_flock; then
        [ -f "$1" ] || exit 0
        exec 7<>"$1" || exit 2
        hmbird_try_lock 7
    else
        hmbird_fallback_probe "$1"
    fi
)

