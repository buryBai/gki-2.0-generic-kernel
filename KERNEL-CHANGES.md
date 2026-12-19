# 内核改动清单（KERNEL-CHANGES）

当前基线为 AOSP ACK `android15-6.6-lts` 的 Linux **6.6.165**，目标提交 `212c9ae8e217ddecb897bcd3d994c564b3103e97`。构建先从初始提交 `75935bb82f02aecb14e6ff43ac03116b7a6a4242`（6.6.163）重放功能补丁，再完整合入到目标提交的 ACK 差异。

目标为 ARM64、Android 15 KMI 8、4K 页、单片 Image、ThinLTO 与 ACK AutoFDO。在 Actions 运行 **Onyx GKI 6.6.165 public 8**，分支 `onyx-6.6.165`，产物为 `gki-6.6.165-bore411-adios4-hmbird-public`。[工作流](.github/workflows/onyx-6.6.165.yml)

对照物：早期版本（ACK 6.6.158 + 84 个补丁）。

---

## 一、补丁集：84 → 4

新基线已包含原来那 79 个 stable 回补，只保留 4 个真正需要的：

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

`bore/` 下另有早期线的补丁与脚本（`android15-6.6-bore.patch` 179 行精简移植、
`build-sukisu-ak3.sh`、`collect-build.sh` 等），以及 `bootstrap-sufs-bore329-ak3.yml`、
`bootstrap-sufs-bore530-ak3.yml` （已删工作流）两条旧构建线，均非当前版本。

---

## 三、本轮（BORE 4.1.1 + ADIOS 4）相对上一版的变化

| 项 | 上一版 | 本轮 |
|---|---|---|
| BORE | 自维护 179 行精简移植（3.2.9 系） | 上游 4.1.1 适配 ACK 6.6，862 行 |
| ADIOS | ADIOS（OnePlus sm8750 `21a2f5ac…`） | ADIOS 4（`adios4-ack-6.6.patch`），内置并可运行时选择 |
| 版本串 | `-android15-8-susfs-newbase-plus-nothp-boreon-4k` / `-nobore` | `-android15-8-bore411-adios4-4k` |
| 构建线 | `bootstrap-susfs-bore-eevdf-ak3.yml`（两变体 + compare） | `onyx-6.6.165.yml`（Onyx public #8） |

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

当前受审提交的 Actions run `50111819801` 已通过。上一提交 run `50100607343` 的细项证据记录 AutoFDO 参数检查通过，KMI 新增或变化的不匹配为 0、既存不匹配为 8873，缺失提供者与新增导出冲突为 0。两提交间改动为 AK3 元数据。[当前运行](https://github.com/buryBai/gki-2.0-generic-kernel/actions/runs/50111819801) · [细项证据运行](https://github.com/buryBai/gki-2.0-generic-kernel/actions/runs/50100607343)

- 用户反馈最新风驰版本日常使用已不再死机。
- 本次修复涉及黑名单错误返回、WALT 参数校验、ADIOS 深度换算、Windows 工作流路径和当前构建说明，修复后的完整内核编译与设备验证需要使用新提交的结果。
- WALT 帧率接受正整数，换算窗口至少为 1024 ns。非法值返回错误并保留此前有效参数。
- EROFS Zstd 的设备文件系统场景和其他机型、ROM 尚需各自验证。
