# ADIOS & Kernel Tuner v2.27 fixed

This directory contains the repaired module source for the Onyx 6.6.165 build.

The module keeps the complete Fengchi HMBIRD integration. It includes the Fengchi switch, heartbeat service, unlock-time autostart preference, preemption tuning, yield tuning, misfit tuning, WebUI controls, runtime status detection, heartbeat logs, and crash diagnostics.

The repair also keeps the Android compatible directory lock fallback for environments without `flock`, target validation before BORE restoration, scheduler rollback using the active policy, block device rollback on partial failure, render hint clearing, and uninstall cleanup.

The WebUI uses a compact dark control-console layout and keeps the existing command protocol and feature pages.

The locally packaged ZIP is `adios-tuner-webui-v2.27-onyx-public8-fixed-fengchi.zip`.

SHA256

`53979cb48cd6ea0c9942160bd54dd1c418a8f2291236ba61b7713063aac6104e  adios-tuner-webui-v2.27-onyx-public8-fixed-fengchi.zip`
