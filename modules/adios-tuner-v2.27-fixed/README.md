# ADIOS & Kernel Tuner v2.27 fixed

This directory contains the repaired module source for the Onyx 6.6.165 build.

The module keeps the complete Fengchi HMBIRD integration. It includes the Fengchi switch, heartbeat service, unlock-time autostart preference, preemption tuning, yield tuning, misfit tuning, WebUI controls, runtime status detection, heartbeat logs, and crash diagnostics.

The WebUI now uses a black and white system panel style with light and dark themes, a persistent theme switch, a real HMBIRD status card, heartbeat and service state text, loading feedback, Toast messages, reduced-motion support, and mobile safe-area layout. It keeps all existing shell command paths and parameters.

The Onyx page retains function detection and DAMON controls. Fixed defaults are applied at boot for asynchronous reclaim, zero low-latency headroom, THP madvise, KCOMPRESSD, F2FS node cache, and F2FS mount statistics. KSM is not exposed by the WebUI.

The repair also keeps the Android compatible directory lock fallback for environments without `flock`, target validation before BORE restoration, scheduler rollback using the active policy, block device rollback on partial failure, render hint clearing, and uninstall cleanup.

The locally packaged ZIP is `adios-tuner-webui-v2.27-onyx-public8-fixed-fengchi.zip`.

SHA256

`9fcd1702aff1f257a6afdf029882947fbc80eabeaed97e1a415120f27436819  adios-tuner-webui-v2.27-onyx-public8-fixed-fengchi.zip`
