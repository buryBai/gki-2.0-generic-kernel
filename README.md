# GKI 6.6.165

基于 AOSP ACK `android15-6.6-lts`（**Linux 6.6.165**，KMI 8，4K 页，单片内核）自编译的
GKI 2.0 内核，以 AnyKernel3 **只替换 `boot`** 的方式提供，不动机型自带 ramdisk / dtb / vendor_boot。

- 原始内核仓库：[fulu9178/gki-2.0-generic-kernel](https://github.com/fulu9178/gki-2.0-generic-kernel)
- 本仓库：换新基线、补丁集精简到 4 个、加入 root / 隐藏 / 内存 / IO / 网络 / 文件系统增强，并重做 AK3 打包
- 当前版本为 **BORE 4.1.1 + ADIOS 4 + Onyx HMBIRD public #8**
- Onyx 实验构建的开启、调校和构建方法见 [风驰 HMBIRD](#风驰-hmbird)

---

## 当前版本

| 项 | 内容 |
|---|---|
| `uname -r` | `6.6.165-android15-8-bore411-adios4-4k` |
| 初始 ACK | `75935bb82f02aecb14e6ff43ac03116b7a6a4242`，6.6.163，用于重放功能补丁 |
| 目标 ACK | `212c9ae8e217ddecb897bcd3d994c564b3103e97`，完整合入 6.6.165 差异 |
| BORE | **4.1.1**（`bore/bore-4.1.1-ack-6.6.patch`，862 行），开机默认开启 |
| IO 调度 | ADIOS 4 内置，可运行时选择，BFQ / Kyber / mq-deadline 可选 |
| 构建 | GitHub Actions 的 `Onyx GKI 6.6.165 public 8`，分支 `onyx-6.6.165` |
| 产物 | `gki-6.6.165-bore411-adios4-hmbird-public`，包含 AK3、Image、配置与检查证据 |

### 这次动了什么

- BORE 从原来的精简补丁（自维护 179 行，3.2.9 系）换成 **4.1.1**
- ADIOS 换到 **ADIOS 4**
- 合入固定 ACK 6.6.165 更新与 Onyx KMI 兼容补丁
- HMBIRD 包含 WALT 运行队列迁移修复、心跳退出与挂起交接
- MGLRU 默认启用，THP 默认 `madvise`，KSM 扫描器移除
- 黑名单模块返回错误，WALT 帧率校验有效窗口，ADIOS 按位图字限制异步标签

仓库里另留有早期构建线（`bootstrap-sufs-bore329-ak3.yml`、`bootstrap-sufs-bore530-ak3.yml（329 530已删工作流）`、
`bootstrap-susfs-bore-eevdf-ak3.yml` 及 bore 目录下的旧补丁与脚本），**均非当前版本**。

---

## 机型与 ROM 兼容性（先看这里）

**已验证：仅 Redmi Turbo 4 Pro（onyx，SM8735）**，环境为**纯净版 酷安@XMiPort 制作的 18pm 移植包**。

其他机型与 ROM 包一律**未测试**。按以往经验：

| ROM | 预期 |
|---|---|
| 官方包 | 大概率**卡二屏** |
| 官改包 | 大概率**卡二屏，或卡一屏** |

判断标准只有四个：**6.6.x + android15-6.6（KMI 8）+ 4K 页 + 已解锁**。

刷之前先跑这三条：

```
adb shell uname -r
adb shell getconf PAGE_SIZE
adb shell getprop ro.boot.kmi
```

- `uname -r` 不是 `6.6.x` → 停
- `PAGE_SIZE` 不是 `4096` → 停
- KMI 不是 `android15-6.6`（或 `uname` 里带 `-android16-`）→ 停
- 平板 / boot 结构特殊 → 不建议

**跨机型能开机 ≠ 外设正常**。相机、指纹、快充、显示、声音、外置存储都要自己试。

---

## 刷之前必做

**还能开机就先备份当前 boot：**

```
adb shell getprop ro.boot.slot_suffix
adb shell "su -c 'dd if=/dev/block/by-name/boot_a of=/sdcard/boot_backup.img'"
adb pull /sdcard/boot_backup.img
```

**已经卡住进不去系统的话，从你刷的那个 ROM 包里提取 boot 分区**（super.img 或包内
boot.img 解出），不要指望备份。

刷入用 SukiSU-Nova Manager / Kernel Flasher 的「本地安装」或 Recovery：

只替换 `boot`，保留原厂 ramdisk / dtb / vendor_boot，A/B 自动跟随当前槽位。
刷写过程中不要锁屏、不要断电。

刷完装 SukiSU-Nova Manager，状态应显示「工作中」。

---

## 验证

```
adb shell uname -r
# 6.6.165-android15-8-bore411-adios4-4k

adb shell "su -c 'ls /proc/sys/kernel | grep sched_burst'"
# 7 行 → 确认是 BORE 4.1.1（旧版只有一个 sched_bore）

adb shell "su -c 'cat /proc/sys/kernel/sched_bore'"
# 1（proc_dobool 按 %lu 打印，显示 0/1）

adb shell "su -c 'cat /sys/block/sda/queue/scheduler'"
# 可列出 adios，方括号表示当前选择

adb shell "su -c 'cat /sys/block/zram0/comp_algorithm'"
# 应含 [lz4kd]

adb shell "su -c 'cat /proc/sys/net/ipv4/tcp_available_congestion_control'"
# 应含 bbr3
```

debugfs 默认未挂载，`base_slice_ns` 看不到不代表没生效：

```
adb shell "su -c 'mount -t debugfs none /sys/kernel/debug'"
adb shell "su -c 'cat /sys/kernel/debug/sched/base_slice_ns'"
# 4000000（HZ=250，1s/HZ）
```

完整验证见 [BORE-BUILD.md](BORE-BUILD.md)。

---

## BORE 是什么（一句话）

它不管游戏帧率，也不管跑分，它管的是**后台在忙的时候，你前台还能不能滑得动**。

后台装应用、相册备份、`dex2oat` 的时候最明显；空载时感觉不到；跑分党别刷，
可能还掉一两分。

想关就一条命令：

```
su -c 'echo 0 > /proc/sys/kernel/sched_bore'
su -c 'echo 1 > /proc/sys/kernel/sched_bore'
```

重启恢复为 1。参数与调法见 [BORE-BUILD.md](BORE-BUILD.md)。

---

## 功能清单

| 模块 | 内容 |
|---|---|
| **Root** | SukiSU-Nova `builtin-new`（`5a3ec41`），`CONFIG_KSU=y` 内置，非 LKM |
| **隐藏** | SUSFS（`27dd26e1`）+ inline hook：`SUS_PATH` / `SUS_MOUNT` / `SUS_KSTAT` / `SPOOF_UNAME` / `OPEN_REDIRECT` / `SUS_MAP` / `HIDE_KSU_SUSFS_SYMBOLS` / `SPOOF_CMDLINE` / `PRIORITY_UID_FILTER` |
| **CPU 调度** | BORE 4.1.1 开机默认开启，HMBIRD 默认关闭，可由模块开启 |
| **IO 调度** | ADIOS 4 内置，可运行时选择，保留 BFQ / Kyber / mq-deadline |
| **ZRAM** | lz4k / lz4kd（默认 `lz4kd`）、写回（`ZRAM_WRITEBACK`）、多级压缩（`ZRAM_MULTI_COMP`） |
| **网络** | BBR3 + 8 种额外拥塞控制（BIC CDG DCTCP HTCP VEGAS WESTWOOD YEAH ILLINOIS）；队列 CAKE / FQ / FQ_CODEL |
| **内存** | MGLRU 默认启用、PSI/lmkd、iocost、DAMON 冷页回收与 Onyx 公开策略，KSM 扫描器移除 |
| **文件系统** | F2FS：LZ4HC / ZSTD；EROFS：ZSTD 压缩（含 6.6 源码回补） |
| **其他** | 4K 页、单片内核、ThinLTO、ACK AutoFDO、`IKCONFIG_PROC=y`、THP 默认 `madvise` |

---

## 已知问题 / 限制

1. ADIOS 4 可通过 `/sys/block/<dev>/queue/scheduler` 选择，当前调度器以节点中方括号内容为准
2. **SUSFS 需要 `ksu_susfs` 下发隐藏规则才有效果**，不下规则等于没开
3. **不要与 Magisk 混用**（SukiSU-Nova 已内置 root）
4. **跨机型外设不保证全部正常**（能开机 ≠ 全正常）
5. EROFS ZSTD 只验证到编译阶段
6. BORE 长期稳定性仍在观察

---

## 回滚

还能进 fastboot：

```
fastboot flash boot boot_backup.img
```

不确定槽位就两个都刷：

```
fastboot flash boot_a boot_backup.img
fastboot flash boot_b boot_backup.img
```

已经卡住进不去系统：从你刷的 ROM 包提取 boot 分区后同样刷入。

---

## 构建（GitHub Actions）

1. 仓库根目录需要 `gki-sukisu-ak3-overlay.zip`（工作流校验 SHA-256：`ee91800d…cab7abc9`）。
2. Actions → **Onyx GKI 6.6.165 public 8** → **Run workflow** → 分支 `onyx-6.6.165`。
3. 成功后在运行页 **Artifacts** 下载 `gki-6.6.165-bore411-adios4-hmbird-public`，刷机文件为其中的 `AK3_GKI_*.zip`。

关键变量：

| 变量 | 值 | 说明 |
|---|---|---|
| `ACK_COMMIT` | `75935bb82f02aecb14e6ff43ac03116b7a6a4242` | 功能补丁初始基线 |
| `ACK_UPDATE` | `212c9ae8e217ddecb897bcd3d994c564b3103e97` | 目标 ACK 6.6.165 |
| `BORE_PATCH` | `bore/bore-4.1.1-ack-6.6.patch` | BORE 4.1.1 补丁 |
| `FEATURE_ADIOS4` | `1` | ADIOS 4 |
| `FEATURE_BORE` / `BORE_DEFAULT` | `1` | 编译并默认开启 |
| `LOCALVERSION` | `-android15-8-bore411-adios4-4k` | 版本串 |
| `FEATURES` | `3` | ZRAM 写回/多级压缩、CAKE/FQ/FQ_CODEL、8 种 CC、F2FS LZ4HC/ZSTD、EROFS ZSTD |
| `FEATURE_HMBIRD` / `FEATURE_ONYX_PUBLIC` | `1` | HMBIRD 与 Onyx 公开策略 |
| `SKIP_THP` | `1` | 通用增强阶段跳过 THP，公开配置阶段设置为 `madvise` |
| `USE_AFDO` | `1` | 使用 ACK 自带 profile，并检查编译与 ThinLTO 链接参数 |
| `JOBS` | `4` | runner 内存有限 |

---

## 风驰 HMBIRD

### 在 Kernel Tuner 中开启和调校

风驰使用 HMBIRD CPU 调度器。使用前请确认 Onyx（Redmi Turbo 4 Pro）当前运行的内核启用了
`CONFIG_HMBIRD_SCHED=y`，且 Kernel Tuner 有 root 权限访问 `/proc/hmbird_sched/`。
内核侧实现由 heartbeat、stability、disable-diag、walt-drain、recovery 补丁叠加。
当前补丁顺序见构建脚本。用户已反馈最新版本日常使用不再死机。[构建脚本](bore/build-bore411-adios4.sh)

1. 在 SukiSU-Nova 中打开 **Kernel Tuner → 风驰**，点右上角 **刷新**。
2. 点 **开启风驰**，刷新后确认状态为 **已开启**，并查看「开机服务正在喂心跳」和最近一次心跳时间。需要停用时点 **关闭风驰**。
3. 在 **抢占策略** 中选择所需策略，初次使用可选 **默认策略**。点 **应用抢占策略**，在「当前使用…」一行确认已生效的策略。
4. 设置 **让步优化** 的开关、**算法帧率** 和 **余量（μs）**，点 **应用让步优化**，以下方的当前值为准。界面示例为「开启 · 120 FPS · 50 μs」。这里的 FPS 用于计算让步算法的帧周期，余量按微秒填写。

开关和调校仅在本次启动生效。重启后点 **刷新** 确认状态和参数。启用心跳检查时，
开机服务需要持续发送心跳，心跳超时会触发内核关闭风驰。

#### 使用 ADB 核对当前值

```sh
adb shell "su -c 'cat /proc/hmbird_sched/scx_enable'"
adb shell "su -c 'cat /proc/hmbird_sched/hmbird_preempt_policy'"
adb shell "su -c 'cat /proc/hmbird_sched/yield_opt'"
```

`scx_enable` 返回 `1` 表示已开启，`0` 表示已关闭。`yield_opt` 输出中的 `headroom`
以 5 μs 为单位，`headroom=10` 对应界面的 `50 μs`。

### GitHub Actions 构建与 KMI 检查

当前完整构建使用 **Onyx GKI 6.6.165 public 8**，在 **Run workflow** 选择包含本次修复的分支。工作流完成固定源码集成、ARM64 Image 编译和 AK3 打包。[工作流](.github/workflows/onyx-6.6.165.yml)

产物 `gki-6.6.165-bore411-adios4-hmbird-public` 包含刷机用 `AK3_GKI_*.zip`、裸 `Image`、内核配置、`onyx-autofdo.txt`、`onyx-kmi.txt` 和 `SHA256SUMS`。AutoFDO 检查要求编译命令和 ThinLTO 链接命令带有 ACK profile 参数。

KMI 检查以原 BORE／ADIOS4 的导出表为对照，检查新增或变化的 vendor CRC 不匹配、缺失符号提供者和新增导出冲突。报告也会列出既存不匹配。已有 CI 证据记录 `regressions_or_changed_mismatches=0` 与 `preexisting_mismatches=8873`。设备兼容性还需结合目标 ROM 的模块清单和运行结果判断。

早期 6.6.163 编译探针仍保留在 `onyx-fengchi-check/`，其独立工作流和裸 Image 用于对应旧基线的验证。

### 本地构建

在 Linux 安装当前工作流列出的依赖，使用 Clang 18、LLD、LLVM、Python 3 和 `dwarves`。从本仓库根目录依次执行工作流中的 **Prepare repository build inputs**、**Build and package** 和 **Validate and record build** 命令，并导出工作流 `env` 的固定变量。

准备阶段会解压 overlay、应用 6.6.165 HMBIRD 上下文补丁，并将 `bore/` 下的当前脚本安装到 `scripts/`。随后由 `scripts/build-sukisu-ak3.sh` 拉取固定 ACK、集成功能与 6.6.165 更新，再执行构建。最后运行 `bash bore/collect-bore411-adios4.sh` 校验配置、KMI、AutoFDO 和 AK3，输出位于 `evidence/`。[完整构建步骤](.github/workflows/onyx-6.6.165.yml)

---

## 文档

- [BORE-BUILD.md](BORE-BUILD.md)：BORE 4.1.1 的参数、行为变化、真机验证与调参
- [KERNEL-CHANGES.md](KERNEL-CHANGES.md)：完整改动清单与配置
- HMBIRD 编译探针与 KMI 清单见 [onyx-fengchi-check](onyx-fengchi-check/)

---

## 致谢

- fulu9178/gki-2.0-generic-kernel（原始内核与补丁集）
- SukiSU-Nova（root，builtin-new 分支）
- SUSFS（simonpunk）
- WildKernels（AnyKernel3 模板、BBR3 补丁）
- SukiSU_patch（lz4k / lz4kd）
- firelzrd（BORE 原作者）
- ADIOS / ADIOS4 相关上游与 OnePlus 内核参考实现
- 酷安@XMiPort（测试所用 18pm 移植包）

---

## 免责声明

自编译内核，刷机有风险，变砖 / 丢数据自负。请先备份 `boot` 和重要数据，并确认
机型、KMI、页大小匹配。**本包仅在 Turbo 4 Pro + 纯净版 18pm 移植包上验证过**，
其他机型与 ROM 包风险自担。
