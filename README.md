# GKI 6.6 内核（SukiSU-Nova + SUSFS + lz4kd + BBR3 + ADIOS + KSM）

面向 **Redmi Turbo 4 Pro / POCO F7（onyx，SM8735）** 的自编译 GKI 2.0 内核，
基于 ACK `android15-6.6-lts`（**6.6.163**，KMI 8 / 4K 页），
以 AnyKernel3 单刷 `boot` 的方式提供。

- 原始内核仓库：[fulu9178/gki-2.0-generic-kernel](https://github.com/fulu9178/gki-2.0-generic-kernel)
- 本仓库：在其基础上更换新基线、精简补丁集，加入 root / 隐藏 / 内存 / IO / 网络增强，并重做 AK3 打包

---

## 当前版本（已验证）

| 项 | 内容 |
|---|---|
| 版本串 | `6.6.163-android15-8-susfs-newbase-4k` |
| 基线 | ACK `android15-6.6-lts`（6.6.163） |
| 补丁集 | 84 → **4**（只保留 vermagic、LOCALVERSION、单片配置、ThinLTO 符号） |
| 刷入包 | `AK3_GKI_6.6.163-android15-8-susfs-newbase-4k.zip`（24,613,076 字节） |
| SHA256 | `6744f13932c2bc6d55aca3ef8b48a776c2a7089c833e3383fa0c4f02e9854f7e` |
| 真机状态 | ✅ 可开机、无报错 |

旧版本（6.6.158）保留在 Actions 历史里，不再作为主推。

---

## 功能

| 模块 | 内容 |
|---|---|
| Root | SukiSU-Nova `builtin-new`（`CONFIG_KSU=y`，非 LKM） |
| 隐藏 | SUSFS：`SUS_PATH` / `SUS_MOUNT` / `SUS_KSTAT` / `SPOOF_UNAME` / `OPEN_REDIRECT` / `SUS_MAP` / `HIDE_KSU_SUSFS_SYMBOLS` / `SPOOF_CMDLINE` / `PRIORITY_UID_FILTER` |
| ZRAM | lz4k + lz4kd，默认 `lz4kd`；`ZRAM` / `ZSMALLOC` 已内置 |
| IO 调度 | **ADIOS 默认**；保留 BFQ / Kyber / mq-deadline |
| 网络 | BBR3；WireGuard 自带 `=y` |
| 内存 | KSM（默认关）、MGLRU、PSI/lmkd、iocost |
| CPU | 完整抢占 `PREEMPT=y` |
| 文件系统 | F2FS 压缩 + ATGC（上游自带） |
| 其他 | 单片内核、ThinLTO、AK3 只替换 boot 内核 |

**不包含 BORE**，原因见下。

---

## 为什么没有 BORE

BORE 在 6.6.158 / 6.6.163 上均不可用：

- **3.2.9**：能编译，启用后开机死机/重启（与 EEVDF 基线不一致）
- **CachyOS 5.x**：补丁把定义放在 `fair.c`，跳过则链接失败；全量套用则 `nsecs_per_tick` 未定义、`#ifdef` 错位

结论：**BORE 已从所有构建移除**，相关 workflow 仅作历史记录，不要刷。

---

## 刷入

### 1. 备份 boot（必做）

```bash
adb shell getprop ro.boot.slot_suffix
adb shell "su -c 'dd if=/dev/block/by-name/boot_a of=/sdcard/boot_backup.img'"
adb pull /sdcard/boot_backup.img
```

### 2. 刷入

用 Kernel Flasher / SukiSU Manager 的「本地安装」或 Recovery 刷：

```
AK3_GKI_6.6.163-android15-8-susfs-newbase-4k.zip
```

只替换 boot 内核，保留原厂 ramdisk / dtb / vendor_boot，A/B 自动跟随当前 slot。

### 3. 装 Manager

[SukiSU-Nova Manager](https://github.com/SukiSU-Nova/SukiSU-Nova/releases/latest)，状态应显示「工作中」。

---

## 验证

```bash
adb shell uname -r                                        # 6.6.163-android15-8-susfs-newbase-4k
adb shell "su -c id"                                      # uid=0(root)
adb shell "su -c 'cat /sys/block/zram0/comp_algorithm'"   # 含 lz4kd
adb shell "su -c 'cat /sys/block/sda/queue/scheduler'"    # 含 [adios]
adb shell "su -c 'cat /proc/sys/kernel/sched_bore'"       # 不存在（无 BORE）
adb shell "zcat /proc/config.gz | grep -E 'CONFIG_(KSU_SUSFS|MQ_IOSCHED_ADIOS|CRYPTO_LZ4KD|TCP_CONG_BBR3|KSM)'"
```

---

## 配套 KSU 模块（可选）

`adios-tuner-webui-v1.zip`：带 WebUI 的控制台

- 检测 SUSFS / lz4kd / BBR3 / ADIOS / KSM 是否生效
- 固化 ADIOS（开机自动重放）
- 优化 ADIOS（read_ahead_kb / nr_requests / wbt_lat_usec）
- KSM 开/关
- IO 调度器自由切换（adios / bfq / kyber / mq-deadline）
- BBR3 开/关

安装：SukiSU Manager → 模块 → 本地安装 → 重启。
日志：`/storage/emulated/0/Android/adios_tuner.log`

---

## 构建

仓库根目录需要 `gki-sukisu-ak3-overlay.zip`（构建脚本 + AK3 模板 + 文档）。

| workflow | 用途 | 关键 env |
|---|---|---|
| `bootstrap-susfs-newbase-ak3.yml` | **6.6.163 新基线（推荐）** | `NEW_BASE=1`、`ACK_COMMIT=android15-6.6-lts` |
| `bootstrap-susfs-nobore-ak3.yml` | 6.6.158 nobore（旧） | `FEATURE_BORE=0` |
| `bootstrap-susfs-ak3.yml` | 6.6.158 纯 SUSFS | `FEATURES=0` |

### 主要环境变量

| 变量 | 说明 |
|---|---|
| `KSU_REF` | SukiSU-Nova 提交（`5a3ec41`，builtin-new） |
| `SUSFS` | `1` 启用 SUSFS |
| `FEATURES` | `0` / `1`（lz4kd+BBR3）/ `2`（再加 ADIOS） |
| `FEATURE_BORE` | `0` 不编 BORE（当前固定 0） |
| `NEW_BASE` | `1` 新基线模式（只打 0001/0002/0083/0084） |
| `ACK_COMMIT` | `android15-6.6-lts` |
| `LOCALVERSION` | 版本串后缀 |
| `USE_AFDO` | `0`（省时间） |
| `JOBS` | 并行数（runner 建议 4） |

产物在 Actions → 对应 run → **Artifacts**。

---

## 已知问题

1. **BORE 不可用**：已移除
2. ADIOS 为默认调度器，大文件写入场景可切回 `mq-deadline`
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

---

## 致谢

- [fulu9178/gki-2.0-generic-kernel](https://github.com/fulu9178/gki-2.0-generic-kernel)（原始内核与补丁集）
- [SukiSU-Nova](https://github.com/SukiSU-Nova/SukiSU-Nova)（root）
- [SUSFS](https://gitlab.com/simonpunk/susfs4ksu)（simonpunk，隐藏）
- [WildKernels](https://github.com/WildKernels)（AnyKernel3 模板、BBR3 补丁）
- [SukiSU_patch](https://github.com/SukiSU-Nova/SukiSU_patch)（lz4k / lz4kd）
- firelzrd（BORE / ADIOS 原作者）
- OnePlus 内核（ADIOS 参考实现）

---

## 免责声明

自编译内核，刷机有风险，变砖 / 丢数据自负。
请先备份 `boot` 和重要数据，并确认机型、KMI、页大小匹配。
