# 内核改动清单（KERNEL-CHANGES）

基线：AOSP ACK `android15-6.6-lts`，固定提交 `75935bb82f02aecb14e6ff43ac03116b7a6a4242`
（= Linux **6.6.163**，android15-6.6，KMI 8，4K 页，单片内核，ThinLTO）。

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
| 6 | **ADIOS 4** | `bore/adios4-ack-6.6.patch` | ADIOS 4 IO 调度器，设为默认 |
| 7 | EROFS Zstandard 回补 | `bore/erofs-zstd-6.6.patch` | 6.6 主线无 EROFS ZSTD 压缩器，回补后 `CONFIG_EROFS_FS_ZIP_ZSTD` 才真正生效 |
| 8 | 删除 `android/abi_gki_protected_exports_*` | SUSFS 官方建议 | 避免 GKI 保护导出表导致 SUSFS 符号检查失败 |

`bore/` 下另有早期线的补丁与脚本（`android15-6.6-bore.patch` 179 行精简移植、
`build-sukisu-ak3.sh`、`collect-build.sh` 等），以及 `bootstrap-sufs-bore329-ak3.yml`、
`bootstrap-sufs-bore530-ak3.yml` （已删工作流）两条旧构建线，均非当前版本。

---

## 三、本轮（BORE 4.1.1 + ADIOS 4）相对上一版的变化

| 项 | 上一版 | 本轮 |
|---|---|---|
| BORE | 自维护 179 行精简移植（3.2.9 系） | 上游 4.1.1 适配 ACK 6.6，862 行 |
| ADIOS | ADIOS（OnePlus sm8750 `21a2f5ac…`） | ADIOS 4（`adios4-ack-6.6.patch`），仍为默认调度器 |
| 版本串 | `-android15-8-susfs-newbase-plus-nothp-boreon-4k` / `-nobore` | `-android15-8-bore411-adios4-4k` |
| 构建线 | `bootstrap-susfs-bore-eevdf-ak3.yml`（两变体 + compare） | `bootstrap-bore411-adios4-ak3.yml`（单变体） |

### BORE 4.1.1 带来的行为差异（详见 BORE-BUILD.md）

- sysctl 从 1 个变 8 个（`sched_burst_*`），罚分等级从 6 提到 39
- 新增 fork 继承（child_burst 缓存 + atavistic 拓扑继承）
- 罚分从"只给 vruntime 乘系数"改为织入 EEVDF 记账：时间片缩放、权重反缩放、
  deadline 重缩放、`avg_vruntime` 重新记账
- **基础时间片从 700 µs 改为 `1s / HZ`（HZ=250 即 4 ms）**，`sched_tunable_scaling`
  强制 `NONE`，另设 `min_base_slice = 2 ms`
- KABI 4 个预留槽位全部使用

### ADIOS 4

设为默认 IO 调度器（`MQ_IOSCHED_ADIOS` + `DEFAULT_ADIOS`），BFQ / Kyber / mq-deadline 保留。
大文件写入场景建议切回 `mq-deadline`。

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
| `MQ_IOSCHED_ADIOS` + `DEFAULT_ADIOS` | y |
| `ZRAM` + `ZRAM_WRITEBACK` + `ZRAM_MULTI_COMP` | y，默认压缩 `lz4kd` |
| `NET_SCH_CAKE` / `FQ` / `FQ_CODEL` | y |
| `TCP_CONG_BBR3` + 8 种额外拥塞控制 | y |
| `F2FS_FS_LZ4HC` / `F2FS_FS_ZSTD` | y |
| `EROFS_FS_ZIP_ZSTD` | y（依赖源码回补） |
| `KSM` | y（默认关，运行时开） |
| `MGLRU` / `PSI` / `IKCONFIG_PROC` | y |
| `TRANSPARENT_HUGEPAGE` | 保持 ACK 基线，未改动（`SKIP_THP=1`） |

---

## 五、验证状态

- 编译：GitHub Actions 通过（`bootstrap-bore411-adios4-ak3.yml`）
- 真机：仅 **Redmi Turbo 4 Pro（onyx，SM8735）**，环境为纯净版 酷安 @XMiPort 制作的 18pm 移植包
- 其他机型与 ROM 包**均未测试**
- EROFS ZSTD 仍只验证到编译阶段
