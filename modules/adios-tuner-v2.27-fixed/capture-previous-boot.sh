#!/system/bin/sh
# Save the ends of bounded previous-boot logs before userspace can clear pstore.
umask 077

BASE=/data/adb/adios_tuner_v29_pstore
CURRENT=$BASE/current
PROC=/proc
PSTORE=/sys/fs/pstore
VENDOR_KMSG=/data/vendor/diag/last_kmsg
MAX_BYTES=262144

[ ! -L "$BASE" ] || exit 0
mkdir -p "$BASE" || exit 0
[ ! -L "$CURRENT" ] || exit 0
chmod 700 "$BASE" 2>/dev/null || :

STAGE=$BASE/.capture.$$
OLD=$BASE/.current.old
mkdir "$STAGE" 2>/dev/null || exit 0
trap 'rm -rf "$STAGE"' EXIT HUP INT TERM

if [ ! -e "$CURRENT" ] && [ ! -L "$CURRENT" ] &&
   [ -d "$OLD" ] && [ ! -L "$OLD" ]; then
    mv "$OLD" "$CURRENT" || exit 0
fi

count=0
capture_file() {
    source=$1
    name=$2
    [ -f "$source" ] && [ -r "$source" ] && [ ! -L "$source" ] || return 0
    tail -c "$MAX_BYTES" "$source" > "$STAGE/$name" 2>/dev/null || {
        rm -f "$STAGE/$name"
        return 0
    }
    [ -s "$STAGE/$name" ] || { rm -f "$STAGE/$name"; return 0; }
    printf '%s <- %s\n' "$name" "$source" >> "$STAGE/sources.txt"
    count=$((count + 1))
}

pstore_count=0
for record in "$PSTORE"/dmesg-* "$PSTORE"/console-*; do
    [ "$pstore_count" -lt 4 ] || break
    [ -f "$record" ] || continue
    capture_file "$record" "pstore_${record##*/}"
    pstore_count=$((pstore_count + 1))
done
capture_file "$VENDOR_KMSG" vendor_last_kmsg
capture_file "$PROC/last_kmsg" proc_last_kmsg

[ "$count" -gt 0 ] || exit 0
{
    printf 'captured_at='
    date '+%Y-%m-%d %H:%M:%S %z' 2>/dev/null || printf 'unknown\n'
    if [ -r "$PROC/sys/kernel/random/boot_id" ]; then
        printf 'capture_boot_id='
        cat "$PROC/sys/kernel/random/boot_id" 2>/dev/null
    fi
    printf 'source_count=%s\n' "$count"
    printf 'maximum_bytes_per_source=%s\n' "$MAX_BYTES"
} > "$STAGE/capture-info.txt"

if [ -e "$CURRENT" ] || [ -L "$CURRENT" ]; then
    [ -d "$CURRENT" ] && [ ! -L "$CURRENT" ] || exit 0
    if [ -e "$OLD" ] || [ -L "$OLD" ]; then
        [ -d "$OLD" ] && [ ! -L "$OLD" ] || exit 0
        rm -rf "$OLD" || exit 0
    fi
    mv "$CURRENT" "$OLD" || exit 0
fi
if ! mv "$STAGE" "$CURRENT"; then
    [ ! -d "$OLD" ] || mv "$OLD" "$CURRENT" 2>/dev/null || :
    exit 0
fi
rm -rf "$OLD"
trap - EXIT HUP INT TERM
exit 0

