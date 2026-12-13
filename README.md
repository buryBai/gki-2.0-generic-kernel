# GKI 6.6.163

基于 AOSP ACK `android15-6.6-lts`（**Linux 6.6.163**，KMI 8，4K 页，单片内核）自编译的
GKI 2.0 内核，以 AnyKernel3 **只替换 `boot`** 的方式提供，不动机型自带 ramdisk / dtb / vendor_boot。

- 原始内核仓库：[fulu9178/gki-2.0-generic-kernel](https://github.com/fulu9178/gki-2.0-generic-kernel)
- 本仓库：换新基线、补丁集精简到 4 个、加入 root / 隐藏 / 内存 / IO / 网络 / 文件系统增强，并重做 AK3 打包
- 当前版本：**BORE 4.1.1 + ADIOS 4**
- Onyx 实验构建的开启、调校和构建方法见 [风驰 HMBIRD](#风驰-hmbird)

---

## 当前版本

| 项 | 内容 |
|---|---|
| `uname -r` | `6.6.163-android15-8-bore411-adios4-4k` |
| 基线提交 | `75935bb82f02aecb14e6ff43ac03116b7a6a4242`（ACK `android15-6.6-lts` = 6.6.163） |
| BORE | **4.1.1**（`bore/bore-4.1.1-ack-6.6.patch`，862 行），开机默认开启 |
| IO 调度 | **ADIOS 4 默认**（`MQ_IOSCHED_ADIOS` + `DEFAULT_ADIOS`），BFQ / Kyber / mq-deadline 保留 |
| 构建 | GitHub Actions：`GKI 6.6.163 BORE 4.1.1 + ADIOS4 test` |
| 产物 | Actions artifact：`gki-6.6.163-bore411-adios4` |

### 这次动了什么

- BORE 从原来的精简补丁（自维护 179 行，3.2.9 系）换成 **4.1.1**
- ADIOS 换到 **ADIOS 4**
- 基线不变，仍为 6.6.163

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
# 6.6.163-android15-8-bore411-adios4-4k

adb shell "su -c 'ls /proc/sys/kernel | grep sched_burst'"
# 7 行 → 确认是 BORE 4.1.1（旧版只有一个 sched_bore）

adb shell "su -c 'cat /proc/sys/kernel/sched_bore'"
# 1（proc_dobool 按 %lu 打印，显示 0/1）

adb shell "su -c 'cat /sys/block/sda/queue/scheduler'"
# 应含 [adios]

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
| **CPU 调度** | BORE 4.1.1，开机默认开启；EEVDF 基线 |
| **IO 调度** | ADIOS 4 默认，保留 BFQ / Kyber / mq-deadline |
| **ZRAM** | lz4k / lz4kd（默认 `lz4kd`）、写回（`ZRAM_WRITEBACK`）、多级压缩（`ZRAM_MULTI_COMP`） |
| **网络** | BBR3 + 8 种额外拥塞控制（BIC CDG DCTCP HTCP VEGAS WESTWOOD YEAH ILLINOIS）；队列 CAKE / FQ / FQ_CODEL |
| **内存** | KSM（默认关）、MGLRU、PSI/lmkd、iocost |
| **文件系统** | F2FS：LZ4HC / ZSTD；EROFS：ZSTD 压缩（含 6.6 源码回补） |
| **其他** | 4K 页、单片内核、ThinLTO、`IKCONFIG_PROC=y`（读 `/proc/config.gz`）、THP 保持 ACK 基线 |

---

## 已知问题 / 限制

1. **ADIOS 4 是默认调度器**，大文件写入场景觉得慢就切回 `mq-deadline`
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
2. Actions → **GKI 6.6.163 BORE 4.1.1 + ADIOS4 test** → **Run workflow** → 分支 `main`。
3. 构建约 20–30 分钟；产物在运行页底部 **Artifacts** 下载。

关键变量：

| 变量 | 值 | 说明 |
|---|---|---|
| `ACK_COMMIT` | `75935bb8…` | 固定 ACK 6.6.163 提交 |
| `BORE_PATCH` | `bore/bore-4.1.1-ack-6.6.patch` | BORE 4.1.1 补丁 |
| `FEATURE_ADIOS4` | `1` | ADIOS 4 |
| `FEATURE_BORE` / `BORE_DEFAULT` | `1` | 编译并默认开启 |
| `LOCALVERSION` | `-android15-8-bore411-adios4-4k` | 版本串 |
| `FEATURES` | `3` | ZRAM 写回/多级压缩、CAKE/FQ/FQ_CODEL、8 种 CC、F2FS LZ4HC/ZSTD、EROFS ZSTD |
| `SKIP_THP` | `1` | 不动 THP 配置 |
| `USE_AFDO` | `0` | 关闭 AutoFDO |
| `JOBS` | `4` | runner 内存有限 |

---

## 风驰 HMBIRD

### 在 Kernel Tuner 中开启和调校

风驰使用 HMBIRD CPU 调度器。使用前请确认 Onyx（Redmi Turbo 4 Pro）当前运行的内核启用了
`CONFIG_HMBIRD_SCHED=y`，且 Kernel Tuner 有 root 权限访问 `/proc/hmbird_sched/`。
内核侧实现见 [HMBIRD 补丁](onyx-fengchi-check/onyx-hmbird-wip.patch)。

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

在 **Actions** 页选择工作流，再点 **Run workflow**。

- **Onyx HMBIRD compile probe** 默认只编译关键目标文件。勾选 `full_kmi` 后会构建基线和补丁内核，将其导出符号 CRC 与 vendor ramdisk 模块清单比对，并归档调度器结构体布局报告。[工作流](.github/workflows/onyx-hmbird-probe.yml)
- **Onyx HMBIRD 6.6.163 build** 会执行完整构建，并按 X-MiPort OS4.0.36 的模块清单进行严格检查。补丁引入或改变的 CRC 不匹配、已有的 CRC 不匹配，以及找不到提供者的版本化符号都会使检查失败。[工作流](.github/workflows/onyx-hmbird-6.6.163.yml)

在 **Artifacts** 中下载 `onyx-hmbird-compile-probe` 查看日志、配置和已生成的报告。
完整流程成功后，`onyx-hmbird-test-image` 提供裸 ARM64 `Image` 和 `Image.sha256`。
上机前需将 `Image` 封装进与目标机型及 ROM 匹配的启动镜像。

### 本地构建

在 Linux 上安装工作流所列依赖（包括 Clang 18、LLD、LLVM 和 `dwarves`）。将
`unmoved21/android_kernel_xiaomi_onyx` 检出到与本仓库同级的 `../ack-src`，固定到提交
`75935bb82f02aecb14e6ff43ac03116b7a6a4242`。脚本会在源码目录应用补丁，每次运行需准备干净的检出和独立的输出目录。

从本仓库根目录运行完整构建。将 `FULL_KMI` 改为 `0` 可只编译关键目标文件。

```bash
FULL_KMI=1 bash onyx-fengchi-check/build-probe.sh ../ack-src ../hmbird-out
```

完整构建会生成 `kmi-report.txt` 和裸 `Image`。构建完成后可运行下列命令，
比对调度器结构体布局并执行 X-MiPort 模块清单的严格检查。

```bash
hmbird_out=../hmbird-out

bash onyx-fengchi-check/compare_sched_layout.sh \
  "$hmbird_out/kmi-baseline/vmlinux" "$hmbird_out/vmlinux" "$hmbird_out/layout"

python3 onyx-fengchi-check/compare_vendor_kmi.py --include-modular --strict \
  onyx-fengchi-check/onyx-miport-vendor-kmi.json \
  "$hmbird_out/kmi-baseline/Module.symvers" "$hmbird_out/Module.symvers"
```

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
