#!/system/bin/sh
MODDIR=${0%/*}
LOG=/data/adb/adios_tuner_v29_boot.log
LOGDIR=/storage/emulated/0/Android/adios_tuner
while [ ! -e "$MODDIR/disable" ] && [ ! -e "$MODDIR/remove" ]; do
    [ "$(getprop sys.boot_completed)" != 1 ] || break
    sleep 2
done
[ ! -e "$MODDIR/disable" ] && [ ! -e "$MODDIR/remove" ] || exit 0
umask 077
if [ "$(getprop sys.boot_completed)" = 1 ]; then
    {
        date
        sh "$MODDIR/apply.sh" boot
        sh "$MODDIR/onyx.sh" boot
    } > "$LOG" 2>&1
    if [ -d /storage/emulated/0/Android ] && mkdir -p "$LOGDIR"; then
        cp "$LOG" "$LOGDIR/boot.log"
    fi
fi
exit 0

