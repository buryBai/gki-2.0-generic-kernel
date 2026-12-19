#!/system/bin/sh
# Saved settings belong to this release. Runtime values reset on reboot.
rm -f /data/adb/adios_tuner_v29.conf /data/adb/adios_tuner_v29.conf.lock /data/adb/adios_tuner_hmbird.conf \
    /data/adb/adios_tuner_onyx_runtime.lock /data/adb/adios_tuner_onyx.conf \
    /data/adb/adios_tuner_v29_boot.log
[ -d /data/adb/adios_tuner_v29.conf.lock.d ] && [ ! -L /data/adb/adios_tuner_v29.conf.lock.d ] &&
    rm -rf /data/adb/adios_tuner_v29.conf.lock.d
[ -d /data/adb/adios_tuner_onyx_runtime.lock.d ] && [ ! -L /data/adb/adios_tuner_onyx_runtime.lock.d ] &&
    rm -rf /data/adb/adios_tuner_onyx_runtime.lock.d
if [ -d /data/adb/adios_tuner_v29_pstore ] && [ ! -L /data/adb/adios_tuner_v29_pstore ]; then
    rm -rf /data/adb/adios_tuner_v29_pstore
fi
if [ -d /storage/emulated/0/Android/adios_tuner ] && [ ! -L /storage/emulated/0/Android/adios_tuner ]; then
    rm -rf /storage/emulated/0/Android/adios_tuner
fi

