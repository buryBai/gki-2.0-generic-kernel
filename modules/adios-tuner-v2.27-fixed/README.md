# ADIOS & Kernel Tuner v2.27 fixed

This directory contains the repaired module source for the Onyx 6.6.165 build.

The module keeps the complete Fengchi HMBIRD integration. It includes the Fengchi switch, heartbeat service, unlock-time autostart preference, preemption tuning, yield tuning, misfit tuning, WebUI controls, runtime status detection, heartbeat logs, and crash diagnostics.

The compact WebUI follows the system light or dark appearance, uses restrained transitions, and keeps the feature pages focused. The Onyx page retains function detection and DAMON controls. Fixed defaults are applied at boot for asynchronous reclaim, zero low-latency headroom, THP madvise, KCOMPRESSD, F2FS node cache, and F2FS mount statistics.

The repair also keeps the Android compatible directory lock fallback for environments without `flock`, target validation before BORE restoration, scheduler rollback using the active policy, block device rollback on partial failure, render hint clearing, and uninstall cleanup.

The locally packaged ZIP is `adios-tuner-webui-v2.27-onyx-public8-fixed-fengchi.zip`.

SHA256

`43bdb61d4d7c1342c3ac0b9ab993b44c482490a59f038dbb955e62ddb00d2e99  adios-tuner-webui-v2.27-onyx-public8-fixed-fengchi.zip`
