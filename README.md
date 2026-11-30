# GKI 6.6 内核（SukiSU-Nova + SUSFS + lz4kd + BBR3 + ADIOS + KSM）

自编译的 Android GKI 2.0 内核，面向 **Redmi Turbo 4 Pro / POCO F7（onyx，SM8735）**，
基于 ACK `android15-6.6`（KMI 8 / 4K 页），以 AnyKernel3 单刷 `boot` 的方式提供。

- 原始内核仓库：[fulu9178/gki-2.0-generic-kernel](https://github.com/fulu9178/gki-2.0-generic-kernel)
- 本仓库：在其 84 个补丁的基础上，加入 root、隐藏、ZRAM 压缩、IO/网络/内存增强，并重做 AK3 打包

---

## 当前版本

| 版本 | 基线 | 内容 | 状态 |
|---|---|---|---|
| **nobore**（推荐） | 6.6.158 | SUSFS + lz4kd + BBR3 + ADIOS + KSM | ✅ 真机验证可开机 |
| **newbase**（测试） | 6.6.163（ACK `android15-6.6-lts`） | 同上，补丁集 84 → 4 | 🧪 构建/验证中 |
| SUSFS 单版 | 6.6.158 | 仅 root + SUSFS + KSM | ✅ 可开机 |

版本串：

```
6.6.158-android15-8-susfs-nobore-4k
6.6.163-android15-8-susfs-newbase-4k
```

---

## 功能

| 模块 | 内容 |
|---|---|
| Root | SukiSU-Nova `builtin-new`（`CONFIG_KSU=y`，非 LKM） |
| 隐藏 | SUSFS：`SUS_PATH` / `SUS_MOUNT` / `SUS_KSTAT` / `SPOOF_UNAME` / `OPEN_REDIRECT` / `SUS_MAP` / `HIDE_KSU_SUSFS_SYMBOLS` / `SPOOF_CMDLINE` / `PRIORITY_UID_FILTER` |
| ZRAM | lz4k + lz4kd，默认 `lz4kd`；`ZRAM` / `ZSMALLOC` 已内置 |
| IO 调度 | ADIOS 默认；保留 BFQ / Kyber / mq-deadline |
| 网络 | BBR3；WireGuard 自带 `=y` |
| 内存 | KSM（默认关）、MGLRU、PSI/lmkd、iocost |
| CPU | 完整抢占 `PREEMPT=y` |
| 文件系统 | F2FS 压缩 + ATGC（上游自带，挂载参数开启） |
| 其他 | 单片内核、ThinLTO、AK3 只替换 boot 内核 |

**不包含 BORE**（原因见下）。

---

## BORE 为什么没有

BORE 在 6.6.158 上不可用：

- **3.2.9**：14 个 hunk 成功 13 个，能编译；启用后开机死机/重启（与 6.6.158 的 EEVDF 基线不一致）
- **CachyOS 5.x**：补丁把 `sysctl_sched_min_base_slice`、`reweight_entity` 等定义放在 `fair.c`，跳过 `fair.c` 会链接失败；全量套用则 `nsecs_per_tick` 未定义、`#ifdef` 错位

结论：**BORE 已从所有构建移除**，`bootstrap-susfs-bore*` 系列 workflow 仅作历史记录，不要刷。

---

## 构建（GitHub Actions）

### 需要的文件

仓库根目录放：`gki-sukisu-ak3-overlay.zip`（构建脚本 + AK3 模板 + 文档）。

### 可用 workflow

| 文件 | 用途 | 关键 env |
|---|---|---|
| `.github/workflows/bootstrap-susfs-nobore-ak3.yml` | 6.6.158 nobore | `FEATURES=2`、`FEATURE_BORE=0` |
| `.github/workflows/bootstrap-susfs-newbase-ak3.yml` | 6.6.163 新基线 | `NEW_BASE=1`、`ACK_COMMIT=android15-6.6-lts` |
| `.github/workflows/bootstrap-susfs-ak3.yml` | 6.6.158 纯 SUSFS | `FEATURES=0` |
| `.github/workflows/bootstrap-susfs-full-ak3.yml` | 6.6.158 + lz4kd + BBR3 | `FEATURES=1` |

### 主要环境变量

| 变量 | 说明 |
|---|---|
| `KSU_REF` | SukiSU-Nova 提交（默认 `5a3ec41`，builtin-new） |
| `SUSFS` | `1` 启用 SUSFS |
| `FEATURES` | `0` 无增强 / `1` lz4kd+BBR3 / `2` 再加 ADIOS |
| `FEATURE_BORE` | `1` 编入 BORE（实验，已废弃）；`0` 不编 |
| `NEW_BASE` | `1` 走新基线模式（只打 0001/0002/0083/0084） |
| `ACK_COMMIT` | 新基线用 `android15-6.6-lts` |
| `LOCALVERSION` | 版本串后缀 |
| `USE_AFDO` | 默认 `0`（省时间） |
| `JOBS` | 并行数（runner 建议 4） |

### 产物

Actions → 对应 run → **Artifacts** → 下载 zip → 解压得到：

```
AK3_GKI_<版本串>_SukiSU-Nova_<commit>_SUSFS_<时间>.zip
```

---

## 刷入

### 1. 备份 boot（必做）

```bash
adb shell getprop ro.boot.slot_suffix
adb shell "su -c 'dd if=/dev/block/by-name/boot_a of=/sdcard/boot_backup.img'"
adb pull /sdcard/boot_backup.img
```

### 2. 刷入

用 Kernel Flasher / SukiSU Manager 的「本地安装」或 Recovery 刷 AK3 zip。
只替换 boot 内核，保留原厂 ramdisk / dtb / vendor_boot，A/B 自动跟随当前 slot。

### 3. 装 Manager

[SukiSU-Nova Manager](https://github.com/SukiSU-Nova/SukiSU-Nova/releases/latest)，状态应显示「工作中」。

---

## 验证

```bash
adb shell uname -r                                        # 版本串
adb shell "su -c id"                                      # uid=0(root)
adb shell "su -c 'cat /sys/block/zram0/comp_algorithm'"   # 含 lz4kd
adb shell "su -c 'cat /sys/block/sda/queue/scheduler'"    # 含 adios
adb shell "zcat /proc/config.gz | grep -E 'CONFIG_(KSU|SCHED_BORE|MQ_IOSCHED_ADIOS|KSM|CRYPTO_LZ4KD)'"
```

---

## 可选调优

```bash
# KSM（默认关）
adb shell "su -c 'echo 1 > /sys/kernel/mm/ksm/run'"

# MGLRU（谨慎，先观察）
adb shell "su -c 'echo 10000 > /sys/kernel/mm/lru_gen/min_ttl_ms'"

# F2FS ATGC
adb shell "su -c 'mount -o remount,atgc /data'"

# 切回 mq-deadline（ADIOS 不顺时）
adb shell "su -c 'echo mq-deadline > /sys/block/sda/queue/scheduler'"
```

KSM 想开机自动启用，可装 KSU 模块（`ksm-autostart-v1.zip`），或往 `/data/adb/service.d/` 放脚本。

---

## 已知问题

1. **BORE 不可用**：见上，已移除
2. ADIOS 设为默认调度器，大文件写入场景可切回 `mq-deadline`
3. KSM 默认关闭，长期开有少量 CPU 开销
4. SUSFS 需要 `ksu_susfs` 模块下发隐藏规则，内核只提供能力
5. 不要与 Magisk 混用
6. 仅适配 GKI 6.6 / KMI 8 / 4K 设备

---

## 回滚

```bash
fastboot flash boot boot_backup.img
# A/B 不确定槽位就两个都刷
fastboot flash boot_a boot_backup.img
fastboot flash boot_b boot_backup.img
```

---

## 文档

- [内核改动清单](KERNEL-CHANGES.md)
- [构建与刷入详细说明](README-sukisu-ak3.md)

---

## 致谢

- [fulu9178/gki-2.0-generic-kernel](https://github.com/fulu9178/gki-2.0-generic-kernel)（原始内核与 84 个补丁）
- [SukiSU-Nova](https://github.com/SukiSU-Nova/SukiSU-Nova)（root）
- [SUSFS](https://gitlab.com/simonpunk/susfs4ksu)（simonpunk，隐藏）
- [WildKernels](https://github.com/WildKernels)（AnyKernel3 模板、BBR3 补丁）
- [SukiSU_patch](https://github.com/SukiSU-Nova/SukiSU_patch)（lz4k / lz4kd）
- firelzrd（BORE / ADIOS 原作者）
- OnePlus 内核（ADIOS 参考实现）

---

## 免责声明

自编译内核，刷机有风险，变砖 / 丢数据自负。请先备份 `boot` 和重要数据，并确认机型、KMI、页大小匹配。
