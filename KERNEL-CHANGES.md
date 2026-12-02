# 内核改动清单（KERNEL-CHANGES）

基线：AOSP ACK `android15-6.6-lts`，固定提交 `75935bb82f02aecb14e6ff43ac03116b7a6a4242`
（= Linux **6.6.163**，android15-6.6，KMI 8，4K 页，单片内核，ThinLTO）

对照物：`fulu9178/gki-2.0-generic-kernel`（ACK 6.6.158 + 84 个补丁）

---

## 一、补丁集：84 → 4

新基线已经包含原来那 79 个 stable 回补，只保留 4 个真正需要的：

| 补丁 | 作用 |
|---|---|
| `0001` | 跳过内核模块 vermagic + CRC 校验；修复 OpenSSL3 下 `extract-cert` 构建 |
| `0002` | 版本串改为 `-android15-8-4k`，关闭 `LOCALVERSION_AUTO`（避免重复拼接） |
| `0083` | `arm64: gki_defconfig` 对齐单体内核配置（打不上时自动生成等价的 defconfig 改写） |
| `0084` | LTO：让 ThinLTO 内部化的 static 保留原始符号名 |

---

## 二、功能补丁与源码集成

| # | 改动 | 来源 | 作用 |
|---|---|---|---|
| 1 | `drivers/kernelsu` 软链 + `drivers/Makefile` / `Kconfig` 注入 | SukiSU-Nova `builtin-new`，`5a3ec414…` | KernelSU 编进内核（`CONFIG_KSU=y`，非 LKM） |
| 2 | SUSFS 内核补丁 + `fs/susfs.c`、`include/linux/susfs.h`、`susfs_def.h` | susfs4ksu，`27dd26e1…` | VFS 层隐藏：路径 / 挂载 / kstat / open / maps，uname / cmdline 伪造，符号隐藏 |
| 3 | lz4k / lz4kd 压缩算法 | SukiSU_patch `other/zram`，`4ee085a3…` | ZRAM 增加 lz4k / lz4kd，默认 lz4kd |
| 4 | BBR3 补丁 | WildKernels `kernel_patches/bbrv3`，`70c394f1…` | 新增 BBR3 拥塞控制 |
| 5 | ADIOS 调度器 | OnePlus sm8750 6.6 提交 `21a2f5a…`（剔除与 lz4kd 冲突的 `kernel/module/main.c` 部分） | 自适应截止时间 IO 调度器，并被设为默认 |
| 6 | **BORE 调度器补丁** | `bore/android15-6.6-bore.patch`（自维护，SHA-256 `f3d3ffb2…479606`） | EEVDF 上的 burst 感知调度；`BORE_DEFAULT=1` 时把 `kernel/sched/fair.c` 中 `sched_bore` 初值改为 1，**开机即启用** |
| 7 | **EROFS Zstandard 回补** | `bore/erofs-zstd-6.6.patch`（上游 `7c35de4d…` + 截断输入修复 `f2a12cc3…`，SHA-256 `2740b4af…7096f`） | 6.6 主线没有 EROFS ZSTD 压缩器，需要源码回补后 `CONFIG_EROFS_FS_ZIP_ZSTD` 才能真正生效；12 处上下文按固定 ACK 提交生成 |
| 8 | 删除 `android/abi_gki_protected_exports_*` | SUSFS 官方建议 | 避免 GKI 保护导出表导致 SUSFS 符号检查失败 |

---

## 三、内核配置

### root 与隐藏

| 配置 | 值 |
|---|---|
| `KSU` / `KSU_LSM_SECURITY_HOOKS` / `KSU_FEATURE_ADBROOT` / `KSU_HEURISTIC_IN_TREE_BUILD` | y |
| `KSU_SUSFS` + `INLINE_HOOK` | y |
| `SUS_PATH` / `SUS_MOUNT` / `SUS_KSTAT` / `SPOOF_UNAME` / `SPOOF_CMDLINE_OR_BOOTCONFIG` / `OPEN_REDIRECT` / `SUS_MAP` / `ENABLE_LOG` / `HIDE_KSU_SUSFS_SYMBOLS` / `PRIORITY_UID_FILTER` | y |
| `KSU_HACK_ARM64_BRANCH_LINK` / `KSU_TAMPER_SYSCALL_TABLE` | 关（与 SUSFS 内联钩子互斥） |

### 内存与压缩

| 配置 | 值 | 作用 |
|---|---|---|
| `CRYPTO_LZ4K` / `CRYPTO_LZ4KD` | y | 新算法 |
| `LZ4K_COMPRESS` / `LZ4K_DECOMPRESS` / `LZ4KD_COMPRESS` / `LZ4KD_DECOMPRESS` | y | 压缩/解压实现 |
| `ZRAM` / `ZSMALLOC` | y（原为 m） | 内置，不依赖厂商模块 |
| `ZRAM_DEF_COMP_LZ4KD` | y | `CONFIG_ZRAM_DEF_COMP="lz4kd"` |
| `ZRAM_WRITEBACK` | y | 支持写回后端设备 |
| `ZRAM_MULTI_COMP` | y | 多级压缩 |
| `KSM` | y | 同页合并（运行时默认关） |
| `PSI` / `MEMCG` | y | 供 lmkd 判断内存压力 |

### 调度与 IO

| 配置 | 值 | 作用 |
|---|---|---|
| `SCHED_BORE` | y | BORE；boreon 版编译默认值 = 1 |
| `MQ_IOSCHED_ADIOS` / `MQ_IOSCHED_DEFAULT_ADIOS` | y | ADIOS 并设为默认 |
| `MQ_IOSCHED_BFQ` / `KYBER` / `DEADLINE` | y | 保留可切换 |
| `PREEMPT` | y | 完整抢占（基线自带） |

### 网络

| 配置 | 值 |
|---|---|
| `TCP_CONG_BBR3` | y |
| `TCP_CONG_BIC` / `CDG` / `DCTCP` / `HTCP` / `VEGAS` / `WESTWOOD` / `YEAH` / `ILLINOIS` | y（`CUBIC` / `BBR` 基线自带） |
| `NET_SCH_CAKE` / `NET_SCH_FQ` / `NET_SCH_FQ_CODEL` | y |
| WireGuard | y（基线自带） |

### 文件系统

| 配置 | 值 |
|---|---|
| `F2FS_FS_COMPRESSION` / `F2FS_FS_LZ4HC` / `F2FS_FS_ZSTD` | y |
| `EROFS_FS` / `EROFS_FS_ZIP` / `EROFS_FS_ZIP_ZSTD` | y |
| `ZSTD_DECOMPRESS` | y |

### 构建与版本

| 配置 | 值 |
|---|---|
| `IKCONFIG` / `IKCONFIG_PROC` | y（`/proc/config.gz` 可读，模块据此做能力检测） |
| `LOCALVERSION_AUTO` | 关 |
| `LOCALVERSION` | 按变体：`-android15-8-susfs-newbase-plus-nothp-4k`（nobore）/ `…-plus-nothp-boreon-4k`（boreon） |
| `TRANSPARENT_HUGEPAGE` / `TRANSPARENT_HUGEPAGE_ALWAYS` | 沿用 ACK 基线，**未改**；不加 `READ_ONLY_THP_FOR_FS` |
| `KPM` | 关 |

---

## 四、原本就有、未改动

`PREEMPT` 完整抢占、iocost、MGLRU、WireGuard、`SWAP`、F2FS 压缩 + ATGC、BFQ / Kyber / mq-deadline、
PSI / lmkd、`KALLSYMS`（SUSFS/厂商模块依赖，不能关）、`AUDIT`（影响 SELinux 审计，不关）。

---

## 五、明确没做

| 项 | 原因 |
|---|---|
| 关 `CONFIG_AUDIT` | 影响 SELinux 审计与部分 CTS，收益极低 |
| 关 `CONFIG_KALLSYMS` | SukiSU / SUSFS / 厂商模块全依赖；隐藏由 SUSFS 负责 |
| `psi_memory` 调参 | 主线无此节点，PSI 阈值在 lmkd 用户态 |
| SSG 调度器 | 需 Samsung 6.6 源码适配，未移植 |
| SSH 级「全量拥塞控制」 | 只加 8 种常用 + BBR3，其余未编入 |
| 改 THP | 保持 ACK 基线，避免分片行为变化 |

---

## 六、打包与刷机

| 项 | 内容 |
|---|---|
| 安装器 | Wild Kernels AnyKernel3（`tools/` + `META-INF/` + core） |
| 刷入行为 | `split_boot` 后：无 ramdisk → `flash_boot`；有 ramdisk → `unpack_ramdisk` + `write_boot`。只换 boot 里的 kernel，保留原厂 ramdisk / dtb / vendor_boot，A/B 自动跟随当前 slot |
| 版本串 | 模板里的 `6.6.158` 由工作流改写成 `6.6.163` |
| 权限 | `anykernel.sh` / `magiskboot` / `update-binary` 强制 755 |
| 构建自检 | 配置项逐个 grep、Image 内嵌配置与 `.config` 逐项比对、AK3 内 Image 与编译输出逐字节比对、`sched_bore` sysctl 存在性检查 |

---

## 七、构建状态

| 构建 | 基线 | 版本串 | 状态 |
|---|---|---|---|
| SUSFS 单版 | 6.6.158 | `-android15-8-susfs-4k` | ✅ 成功并验证 |
| + lz4kd + BBR3 | 6.6.158 | `-android15-8-susfs-full-4k` | ✅ 成功 |
| + ADIOS + KSM | 6.6.158 | `-android15-8-susfs-nobore-4k` | ✅ 真机可开机 |
| + BORE 3.2.9 | 6.6.158 | `-android15-8-susfs-full2-4k` | ❌ 开机死机/重启 |
| + BORE 5.x（CachyOS） | 6.6.158 | `-bore530-` | ❌ 补丁/编译失败 |
| 新基线（4 补丁） | **6.6.163** | `-android15-8-susfs-newbase-4k` | ✅ 真机可开机 |
| plus-nothp 全量（nobore） | 6.6.163 | `…-plus-nothp-4k` | ✅ 编译通过 |
| plus-nothp 全量 + BORE 默认开 | 6.6.163 | `…-plus-nothp-boreon-4k` | ✅ 编译通过 |

---

## 八、BORE 结论（历史与现状）

- **6.6.158 + BORE 3.2.9**：14 个 hunk 成功 13 个，能编译；启用后开机死机/重启，EEVDF 的 `avg_vruntime` / `place_entity` 基线不一致
- **6.6.158 + CachyOS 5.x**：补丁把 `sysctl_sched_min_base_slice`、`reweight_entity` 等塞进 `fair.c`，跳过 `fair.c` 会链接失败，全量套用又 `nsecs_per_tick` 未定义
- **6.6.163 + 自维护补丁**：编译通过，`sched_bore=1` 真机实测可用
- **当前做法**：BORE 编译进内核，`BORE_DEFAULT=1` 时把 `fair.c` 的初值改为 1 → 开机第一刻即为 1，不依赖模块或脚本；不想用就刷 nobore 版
- 运行时开关：`/proc/sys/kernel/sched_bore`（0/1，重启回到编译默认值）

---

## 九、版本串对照

| 变体 | `uname -r` |
|---|---|
| boreon（BORE 默认开） | `6.6.163-android15-8-susfs-newbase-plus-nothp-boreon-4k` |
| nobore | `6.6.163-android15-8-susfs-newbase-plus-nothp-4k` |
| 早期已验证版（无 plus-nothp） | `6.6.163-android15-8-susfs-newbase-4k` |
