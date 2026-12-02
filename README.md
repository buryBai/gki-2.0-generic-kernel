# GKI 6.6.163 内核（SukiSU-Nova + SUSFS + lz4kd + BBR3 + ADIOS + BORE + KSM）

基于 AOSP ACK `android15-6.6-lts`（**Linux 6.6.163**，KMI 8，4K 页，单片内核）自编译的
GKI 2.0 内核，以 AnyKernel3 **只替换 `boot`** 的方式提供，不动机型自带 ramdisk / dtb / vendor_boot。

- 原始内核仓库：[fulu9178/gki-2.0-generic-kernel](https://github.com/fulu9178/gki-2.0-generic-kernel)
- 本仓库：换新基线（6.6.158 → 6.6.163）、补丁集精简到 4 个、加入 root / 隐藏 / 内存 / IO / 网络 / 文件系统增强，并重做 AK3 打包
- 主力验证机型：**Redmi Turbo 4 Pro（onyx，SM8735）**

---

## 当前版本

一次构建产出两份内核，除 BORE 与版本串外**完全相同**：

| 变体 | `uname -r` | BORE | 产物 | 状态 |
|---|---|---|---|---|
| **bore-default-on** | `6.6.163-android15-8-susfs-newbase-plus-nothp-boreon-4k` | **开机默认开启**（编译默认值 = 1） | `gki-6.6.163-plus-nothp-bore-default-on` | ✅ 编译通过，⏳ 真机已验证 |
| **nobore** | `6.6.163-android15-8-susfs-newbase-plus-nothp-4k` | 不含 BORE | `gki-6.6.163-plus-nothp-nobore` | ✅ 编译通过，⏳ 真机已验证 |

早期已验证可开机的版本（**不含** plus-nothp 增强项）：
`6.6.163-android15-8-susfs-newbase-4k`，AK3 包 `AK3_GKI_6.6.163-android15-8-susfs-newbase-4k.zip`。

| 项 | 内容 |
|---|---|
| 基线提交 | `75935bb82f02aecb14e6ff43ac03116b7a6a4242`（ACK `android15-6.6-lts` = 6.6.163） |
| 补丁集 | 84 → **4**（vermagic、LOCALVERSION、单片配置、ThinLTO 符号） |
| 工具链 | clang 18 + LLD，ThinLTO，不开 AutoFDO |
| 刷机包 | `AK3_GKI_6.6.163-plus-nothp-bore-default-on.zip` |
| 构建 | GitHub Actions：`GKI 6.6.163 plus-nothp (BORE 默认开启)` |

---

## 机型兼容性

判断标准只有四个：**6.6.x + android15-6.6（KMI 8）+ 4K 页 + 已解锁**。

| 机型 | 状态 | 说明 |
|---|---|---|
| **Redmi Turbo 4 Pro / POCO F7（onyx）** | ✅ 同基线包已验证可开机 | 本包按它构建 |
| **小米 15 / 15 Pro** | 同 KMI，可刷已验证 | 15u不可 |
| **Redmi K90** | 同 KMI，可刷已验证
| **小米 Pad 8 Pro** | ⚠️ 风险较高 | 平板 boot 结构与手机不同，AK3 可能不适用 |
| K100 / 6.12 / 16K 页 / `android16-6.6` | ❌ 不支持 | 内核分支或 KMI 不同 |

### 刷之前先跑这四条

```bash
adb shell uname -r
adb shell getconf PAGE_SIZE
adb shell getprop ro.boot.kmi
adb shell getprop ro.product.device
```

- `uname -r` 不是 `6.6.x` → 停
- `PAGE_SIZE` 不是 `4096` → 停
- KMI 不是 `android15-6.6`（或 `uname` 里带 `-android16-`）→ 停
- 平板 / boot 结构特殊 → 不建议

### 跨机型风险

- **ADIOS 设为默认 IO 调度器**：其他机型存储控制器不同，boot 阶段 IO 异常可能卡开机
- **lz4kd 设为 zram 默认压缩**：个别机型 zram 初始化方式不同，可能 early panic
- **厂商私有符号**：vermagic 已绕过，但私有配置缺失时相机 / 指纹 / 快充等外设可能异常（能开机 ≠ 全正常）

> 跨机型请先备份 `boot`，优先拿备用机测试。

---

## 功能清单

| 模块 | 内容 |
|---|---|
| **Root** | SukiSU-Nova `builtin-new`（`5a3ec41`），`CONFIG_KSU=y` 内置，非 LKM |
| **隐藏** | SUSFS（`27dd26e1`）+ inline hook：`SUS_PATH` / `SUS_MOUNT` / `SUS_KSTAT` / `SPOOF_UNAME` / `OPEN_REDIRECT` / `SUS_MAP` / `HIDE_KSU_SUSFS_SYMBOLS` / `SPOOF_CMDLINE` / `PRIORITY_UID_FILTER` |
| **CPU 调度** | BORE（补丁 `android15-6.6-bore.patch`），bore 版**开机即启用**；EEVDF 基线不变 |
| **IO 调度** | **ADIOS 默认**（`MQ_IOSCHED_ADIOS` + `DEFAULT_ADIOS`），保留 BFQ / Kyber / mq-deadline |
| **ZRAM** | lz4k / lz4kd（默认 `lz4kd`）、**写回**（`ZRAM_WRITEBACK`）、**多级压缩**（`ZRAM_MULTI_COMP`） |
| **网络** | **BBR3** + 额外 8 种拥塞控制（`BIC` `CDG` `DCTCP` `HTCP` `VEGAS` `WESTWOOD` `YEAH` `ILLINOIS`，另含 `CUBIC` / `BBR`）；队列 `CAKE` / `FQ` / `FQ_CODEL` |
| **内存** | KSM（默认关）、MGLRU、PSI/lmkd、iocost |
| **文件系统** | F2FS：LZ4HC / ZSTD 压缩；EROFS：**ZSTD 压缩（含 6.6 源码回补）** |
| **其他** | 4K 页、单片内核、ThinLTO、`IKCONFIG_PROC=y`（可直接读 `/proc/config.gz`）、THP 保持 ACK 基线 |

> THP 没做改动：`TRANSPARENT_HUGEPAGE=y` + `TRANSPARENT_HUGEPAGE_ALWAYS=y`，不额外开 `READ_ONLY_THP_FOR_FS`。

---

## 两版怎么选

| 你想要的 | 刷哪个 |
|---|---|
| 开机就用 BORE（不用脚本、不用模块） | `bore-default-on` |
| 不要 BORE，或担心调度兼容性 | `nobore` |
| 先试 bore，出问题能退 | 两个都下，先刷 boreon，卡开机就刷 nobore |

临时开关 BORE（boreon 版）：

```bash
su -c 'echo 0 > /proc/sys/kernel/sched_bore'   # 关（重启恢复为 1）
su -c 'echo 1 > /proc/sys/kernel/sched_bore'   # 开
```

---

## 构建（GitHub Actions）

1. 仓库根目录需要 `gki-sukisu-ak3-overlay.zip`（工作流会校验 SHA-256：`ee91800d…cab7abc9`），
   以及 `patches/` 下的 `0001` / `0002` / `0083` / `0084` 四个补丁。
2. Actions → 左侧 **GKI 6.6.163 plus-nothp (BORE 默认开启)** → **Run workflow** → 分支 `main`。
3. 两个构建任务并行，约 20–26 分钟；之后 `compare` 做交叉校验（约 1 分钟）。
4. 跑完在运行页底部 **Artifacts** 下载两个产物。

`compare` 校验内容：两版源码清单一致、各自 `kernel.release` 正确、最终 `.config`
**除 `CONFIG_SCHED_BORE` 与 `CONFIG_LOCALVERSION` 外逐行相同**。
它失败不影响产物下载。

### 关键变量

| 变量 | 值 | 说明 |
|---|---|---|
| `ACK_COMMIT` | `75935bb8…` | 固定 ACK 6.6.163 提交 |
| `KSU_REF` | `5a3ec414…` | SukiSU-Nova builtin-new |
| `SUSFS_REF` | `27dd26e1…` | susfs4ksu |
| `LZ4K_RAW` / `BBR3_PATCH_URL` / `ADIOS_PATCH_URL` | 见 workflow | lz4k / BBR3 / ADIOS 来源 |
| `FEATURES` | `3` | ZRAM 写回/多级压缩、CAKE/FQ/FQ_CODEL、8 种 CC、F2FS LZ4HC/ZSTD、EROFS ZSTD |
| `SKIP_THP` | `1` | 不动 THP 配置 |
| `FEATURE_BORE` | `0` / `1` | 是否编译 BORE |
| `BORE_DEFAULT` | `0` / `1` | `1` 时把 `fair.c` 的 `sched_bore` 初值改成 1 |
| `LOCALVERSION` | 按变体 | 两版版本串分开，便于一眼分辨 |
| `USE_AFDO` | `0` | 关闭 AutoFDO |
| `JOBS` | `4` | runner 内存有限 |

### 仓库结构

```
.github/workflows/bootstrap-susfs-bore-eevdf-ak3.yml   两版构建 + compare
bore/
  build-sukisu-ak3.sh      构建入口（支持 BORE_DEFAULT）
  collect-build.sh         产物校验与证据归档（支持 bore-default-on）
  features.sh              FEATURES 级别配置
  integrate-sukisu.sh      拉取并集成 SukiSU-Nova / SUSFS（归档下载 + 重试）
  source-manifest.py       记录源码树快照，供 compare 比对
  android15-6.6-bore.patch BORE 补丁（默认值 0，由 BORE_DEFAULT 改写）
  erofs-zstd-6.6.patch     EROFS Zstandard 回补（12 处上下文按固定 ACK 生成）
gki-sukisu-ak3-overlay.zip  scripts/ 与 ak3/ 模板（工作流解压后注入版本串）
patches/                    0001 / 0002 / 0083 / 0084
```

`ak3/` 不需要提交到仓库：它由 overlay 包解出，工作流会把模板里的 `6.6.158` 改写成 `6.6.163`。

---

## 刷入

### 1. 备份 boot（必做）

```bash
adb shell getprop ro.boot.slot_suffix
adb shell "su -c 'dd if=/dev/block/by-name/boot_a of=/sdcard/boot_backup.img'"
adb pull /sdcard/boot_backup.img
```

### 2. 刷入

用 SukiSU-Nova Manager / Kernel Flasher 的「本地安装」或 Recovery 刷：

```
AK3_GKI_6.6.163-plus-nothp-bore-default-on.zip
```

只替换 `boot` 内核，保留原厂 ramdisk / dtb / vendor_boot，A/B 自动跟随当前 slot。
刷写过程中不要锁屏、不要断电。

### 3. 装 Manager

[SukiSU-Nova Manager](https://github.com/SukiSU-Nova/SukiSU-Nova/releases/latest)，状态应显示「工作中」。

---

## 验证

```bash
adb shell uname -r                                        # 6.6.163-android15-8-susfs-newbase-plus-nothp-boreon-4k
adb shell "su -c id"                                      # uid=0(root)
adb shell "su -c 'cat /proc/sys/kernel/sched_bore'"        # 1（boreon 版，开机即 1）
adb shell "su -c 'cat /sys/block/zram0/comp_algorithm'"    # 含 [lz4kd]
adb shell "su -c 'cat /sys/block/sda/queue/scheduler'"     # 含 [adios]
adb shell "su -c 'cat /proc/sys/net/ipv4/tcp_available_congestion_control'"
                                                           # 应含 bbr3 及其它额外算法
adb shell "zcat /proc/config.gz | grep -E 'CONFIG_(NET_SCH_CAKE|TCP_CONG_BIC|EROFS_FS_ZIP_ZSTD|ZRAM_WRITEBACK)'"
                                                           # 全部 =y
```

跨机型额外检查：WiFi、相机、指纹、快充、显示、声音、外置存储。

---

## 配套调校模块（可选）

`adios-tuner-webui-v2.11.zip`（14,041 字节，SHA-256 `71A490B3…960FFDF5`），带 WebUI：

- BORE 默认开启（**开机最早阶段**写入，无需手动设置一次），可在界面里关掉并持久化
- ADIOS 预读档位（128 / 256 / 512 KiB）
- IO 调度器切换（adios / bfq / kyber / mq-deadline）
- KSM 开关、BBR3 开关、默认队列（fq / fq_codel / cake）、MGLRU TTL
- 内核能力检测：读 `/proc/config.gz`，显示每项是「内置 / 模块 / 未编入」
- ZRAM 与 swap 状态总览

安装：SukiSU Manager → 模块 → 本地安装 → 重启。
日志：`/data/adb/adios_tuner_v29_boot.log`，另有副本 `/storage/emulated/0/Android/adios_tuner/boot.log`。

> 内核本身已经默认开 BORE，模块不是必需品；但如果模块里存过 `BORE=0`，开机会把这个值写回内核。

---

## 已知问题 / 限制

1. **EROFS ZSTD 只验证到编译阶段**：配置与补丁哈希都对得上，但真机读 zstd 压缩的 erofs 镜像尚未验证（分区若是 lz4 压缩则平时用不到）
2. **BORE 稳定性**：`sched_bore=1` 在本机实测可用；长期稳定性仍在观察
3. **ADIOS 是默认调度器**：大文件写入场景可切回 `mq-deadline`
4. **KSM 默认关闭**：长期开启有少量 CPU 开销
5. **SUSFS** 需要 `ksu_susfs` 下发隐藏规则才有效果
6. **不要与 Magisk 混用**（SukiSU-Nova 已内置 root）
7. **跨机型外设不保证全部正常**

---

## 回滚

```bash
fastboot flash boot boot_backup.img
# A/B 不确定槽位就两个都刷
fastboot flash boot_a boot_backup.img
fastboot flash boot_b boot_backup.img
```

---

## 变更记录

| 时间 | 变更 |
|---|---|
| 2026-12 | **plus-nothp 全量 + BORE 默认开启**：ZRAM 写回/多级压缩、CAKE / FQ / FQ_CODEL、8 种额外拥塞控制、F2FS LZ4HC/ZSTD、EROFS ZSTD 回补；BORE 从「编入但默认关」改为编译默认值 1；两版版本串分开；AK3 banner 版本串修正 |
| 2026-12 | 换基线到 ACK `android15-6.6-lts` 6.6.163，补丁集 84 → 4 |
| 2026-12 | BORE 重新引入并真机验证 `sched_bore=1` 可用（此前 3.2.9 死机、CachyOS 5.x 编不过，曾移除） |
| 2026-11 | 6.6.158 基线：SUSFS + lz4kd + BBR3 + ADIOS + KSM，真机可开机 |

---

## 文档

- [内核改动清单](KERNEL-CHANGES.md)
- [构建流程与 BORE 默认开启说明](BORE-BUILD.md)

---

## 致谢

- [fulu9178/gki-2.0-generic-kernel](https://github.com/fulu9178/gki-2.0-generic-kernel)（原始内核与补丁集）
- [SukiSU-Nova](https://github.com/SukiSU-Nova/SukiSU-Nova)（root，builtin-new 分支）
- [SUSFS](https://gitlab.com/simonpunk/susfs4ksu)（simonpunk）
- [WildKernels](https://github.com/WildKernels)（AnyKernel3 模板、BBR3 补丁）
- [SukiSU_patch](https://github.com/SukiSU-Nova/SukiSU_patch)（lz4k / lz4kd）
- firelzrd（BORE / ADIOS 原作者）
- OnePlus 内核（ADIOS 参考实现）

---

## 免责声明

自编译内核，刷机有风险，变砖 / 丢数据自负。
请先备份 `boot` 和重要数据，并确认机型、KMI、页大小匹配。
未验证机型场景，风险自担。

配套调校模块：qq：1132986551
默认不发github 如需要请自行进QQ群取 也可以自行编译
