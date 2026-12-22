# 内核改动清单（KERNEL-CHANGES）

当前基线为 AOSP ACK `android15-6.6-lts` 的 Linux **6.6.165**，目标提交 `212c9ae8e217ddecb897bcd3d994c564b3103e97`。构建先从初始提交 `75935bb82f02aecb14e6ff43ac03116b7a6a4242`（6.6.163）重放功能补丁，再完整合入到目标提交的 ACK 差异。

目标为 ARM64、Android 15 KMI 8、4K 页、单片 Image、ThinLTO 与 ACK AutoFDO。本公开仓库只保留设计说明、构建脚本、补丁与检查参考，不托管构建产物。

对照物：早期版本（ACK 6.6.158 + 84 个补丁）。

---

## 一、补丁集：保留当前构建需要的 4 个

新基线已包含旧版 79 个 stable 回补。当前构建脚本在 `NEW_BASE=1` 时只应用下面四个补丁。旧 6.6.158 补丁队列与其构建入口已从公开参考仓库移除。

| 补丁 | 作用 |
|---|---|
| `0001` | 跳过内核模块 vermagic + CRC 校验；修复 OpenSSL3 下 `extract-cert` 构建 |
| `0002` | 版本串与 `LOCALVERSION_AUTO` 处理 |
| `0083` | `arm64: gki_defconfig` 对齐单体内核配置 |
| `0084` | LTO：让 ThinLTO 内部化的 static 保留原始符号名 |

---

## 二、功能补丁与源码集成

| # | 改动 | 来源 | 作用 |
|---|---|---|---|
| 1 | `drivers/kernelsu` 软链 + `drivers/Makefile` / `Kconfig` 注入 | SukiSU-Nova `5a3ec414…` | KernelSU 编进内核（`CONFIG_KSU=y`，非 LKM） |
| 2 | SUSFS 内核补丁 + `fs/susfs.c` 等 | susfs4ksu `27dd26e1…` | VFS 层隐藏：路径 / 挂载 / kstat / open / maps，uname / cmdline 伪造，符号隐藏 |
| 3 | lz4k / lz4kd 压缩算法 | SukiSU_patch `4ee085a3…` | ZRAM 增加 lz4k / lz4kd，默认 lz4kd |
| 4 | BBR3 补丁 | WildKernels `3a75d651…` | 新增 BBR3 拥塞控制 |
| 5 | **BORE 4.1.1** | `bore/bore-4.1.1-ack-6.6.patch`（862 行，手工适配 ACK 6.6） | EEVDF 上的 burst 感知调度；详情见 [BORE-BUILD.md](BORE-BUILD.md) |
| 6 | **ADIOS 4** | `bore/adios4-ack-6.6.patch` | 内置 ADIOS 4，可运行时选择，异步标签按每个位图字限深 |
| 7 | EROFS Zstandard 回补 | `bore/erofs-zstd-6.6.patch` | 6.6 主线无 EROFS ZSTD 压缩器，回补后 `CONFIG_EROFS_FS_ZIP_ZSTD` 才真正生效 |
| 8 | 删除 `android/abi_gki_protected_exports_*` | SUSFS 官方建议 | 避免 GKI 保护导出表导致 SUSFS 符号检查失败 |
| 9 | ACK 6.6.165 与 KMI 适配 | 固定 `ACK_UPDATE` 与 `bore/onyx-6.6.165-kmi.patch` | 合入稳定更新并适配目标 ROM 模块导入 |
| 10 | HMBIRD | heartbeat、stability、disable-diag、walt-drain、recovery 补丁 | 默认关闭，提供心跳退出、WALT 迁移与挂起交接 |
| 11 | Onyx 公开策略 | no-ksm-kabi、erofs-iostat、public-policy 补丁 | 冷页回收、频率提示、异步回收、ZRAM 次级压缩与节点缓存 |
| 12 | 模块黑名单错误码 | `bore/lz4kd-module-blacklist-error.patch` | 黑名单拒绝返回 `-EPERM`，通过功能集成脚本应用 |

新仓库只保留当前 6.6.165 构建所需的 BORE、ADIOS、HMBIRD、Onyx 策略与 Memcomp 文件。

---

## 三、本轮（BORE 4.1.1 + ADIOS 4）相对上一版的变化

| 项 | 上一版 | 本轮 |
|---|---|---|
| BORE | 自维护 179 行精简移植（3.2.9 系） | 上游 4.1.1 适配 ACK 6.6，862 行 |
| ADIOS | ADIOS（OnePlus sm8750 `21a2f5ac…`） | ADIOS 4（`adios4-ack-6.6.patch`），内置并可运行时选择 |
| 版本串 | `-android15-8-susfs-newbase-plus-nothp-boreon-4k` / `-nobore` | `-BuryKernel-3100-4k` |
| 构建线 | 旧多变体构建（已移除） | `bore/build-bore411-adios4.sh` 与对应配置参考 |

### BORE 4.1.1 带来的行为差异（详见 BORE-BUILD.md）

- sysctl 从 1 个变 8 个（`sched_burst_*`），罚分等级从 6 提到 39
- 新增 fork 继承（child_burst 缓存 + atavistic 拓扑继承）
- 罚分从"只给 vruntime 乘系数"改为织入 EEVDF 记账：时间片缩放、权重反缩放、
  deadline 重缩放、`avg_vruntime` 重新记账
- **基础时间片从 700 µs 改为 `1s / HZ`（HZ=250 即 4 ms）**，`sched_tunable_scaling`
  强制 `NONE`，另设 `min_base_slice = 2 ms`
- KABI 4 个预留槽位全部使用

### ADIOS 4

ADIOS 4 编译内置（`CONFIG_MQ_IOSCHED_ADIOS=y`），可通过 `/sys/block/<dev>/queue/scheduler` 运行时选择。当前构建关闭 `CONFIG_MQ_IOSCHED_DEFAULT_ADIOS`，BFQ / Kyber / mq-deadline 保留。异步深度先按实际调度标签位图深度计算，再换算为每个位图字的上限，队列深度调整后按新位图计算。

---

## 四、内核配置（要点）

### root 与隐藏

| 配置 | 值 |
|---|---|
| `KSU` / `KSU_LSM_SECURITY_HOOKS` / `KSU_FEATURE_ADBROOT` / `KSU_HEURISTIC_IN_TREE_BUILD` | y |
| `KSU_SUSFS` + `INLINE_HOOK` | y |

### 调度 / IO / 内存 / 文件系统

| 配置 | 值 |
|---|---|
| `SCHED_BORE` | y（bore411 线） |
| `MQ_IOSCHED_ADIOS` / `MQ_IOSCHED_DEFAULT_ADIOS` | y / n |
| `HMBIRD_SCHED` | y，运行时默认关闭 |
| `AUTOFDO_CLANG` / ThinLTO | y |
| `ZRAM` + `ZRAM_WRITEBACK` + `ZRAM_MULTI_COMP` | y，默认压缩 `lz4kd` |
| `NET_SCH_CAKE` / `FQ` / `FQ_CODEL` | y |
| `TCP_CONG_BBR3` + 8 种额外拥塞控制 | y |
| `F2FS_FS_LZ4HC` / `F2FS_FS_ZSTD` | y |
| `EROFS_FS_ZIP_ZSTD` | y（依赖源码回补） |
| `KSM` / `ONYX_KSM_KABI_COMPAT` | n / y，保留 KABI 兼容入口 |
| `LRU_GEN` / `LRU_GEN_ENABLED` / `PSI` / `IKCONFIG_PROC` | y |
| `DAMON` / `DAMON_PADDR` / `DAMON_RECLAIM` | y |
| `ONYX_PUBLIC_POLICY` / `ONYX_EROFS_IOSTAT` / `F2FS_IOSTAT` | y |
| `TRANSPARENT_HUGEPAGE` / `TRANSPARENT_HUGEPAGE_MADVISE` | y，默认 `madvise` |

---

## 五、验证状态

迁移前 `memcomp-lab-6.6` 分支的 CI run `51001763683` 已通过，提交为 `8ee6a7c08dbb64d9f0680b3013467597124f62f1`。这是历史构建记录。当前公开仓库不包含 CI workflow 或成品，清理后的公开快照未重新编译。

- 用户反馈最新风驰版本日常使用已不再死机。
- 黑名单错误返回、WALT 参数校验和 ADIOS 深度换算修复包含在上述历史构建提交中。
- WALT 帧率接受正整数，换算窗口至少为 1024 ns。非法值返回错误并保留此前有效参数。
- EROFS Zstd 的设备文件系统场景和其他机型、ROM 尚需各自验证。
