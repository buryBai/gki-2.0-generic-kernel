# 内核改动清单（KERNEL-CHANGES）

基线：`fulu9178/gki-2.0-generic-kernel`（ACK 6.6.158、android15-6.6、KMI 8、4K、单片内核、自带 84 个补丁）

构建产物版本串：`6.6.158-android15-8-susfs-full2-4k`

---

## 一、内核源码改动

| # | 改动 | 来源 | 作用 |
|---|---|---|---|
| 1 | `drivers/kernelsu` 软链 + `drivers/Makefile` / `Kconfig` 注入 | SukiSU-Nova `builtin-new`（commit `5a3ec41`） | 把 KernelSU 内核代码编进内核，提供 root（`CONFIG_KSU=y`） |
| 2 | SUSFS 内核补丁 + `fs/susfs.c`、`include/linux/susfs.h`、`susfs_def.h` | susfs4ksu `gki-android15-6.6`（commit `27dd26e1`） | VFS 层隐藏：路径/挂载/kstat/open/maps、uname/cmdline 伪造、符号隐藏 |
| 3 | lz4k / lz4kd 压缩算法源码 + 补丁 | SukiSU_patch `other/zram` | ZRAM 增加 lz4k/lz4kd，默认 lz4kd |
| 4 | BBR3 补丁 | WildKernels `kernel_patches` `bbrv3` | 新增 BBR3 TCP 拥塞控制 |
| 5 | ADIOS 调度器 | OnePlus sm8750 6.6 提交 `21a2f5a`（已剔除与 lz4kd 冲突的 `kernel/module/main.c` 部分） | 自适应截止时间 IO 调度器，并设为默认 |
| 6 | BORE 调度器补丁 | Gentoo `linux6.6.y-bore3.2.9` | EEVDF 上的 burst 感知调度，提升交互流畅度 |
| 7 | 删除 `android/abi_gki_protected_exports_*` | SUSFS 官方建议 | 避免 GKI 保护导出表导致 SUSFS 模块符号检查失败 |

---

## 二、内核配置

| 配置 | 值 | 作用 |
|---|---|---|
| `CONFIG_KSU` | y | root 核心 |
| `CONFIG_KSU_SUSFS` | y | 启用 SUSFS |
| `CONFIG_KSU_SUSFS_INLINE_HOOK` | y | SUSFS 内联钩子模式 |
| `CONFIG_KSU_SUSFS_SUS_PATH` | y | 隐藏可疑路径 |
| `CONFIG_KSU_SUSFS_SUS_MOUNT` | y | 隐藏可疑挂载 |
| `CONFIG_KSU_SUSFS_SUS_KSTAT` | y | 伪造文件 kstat |
| `CONFIG_KSU_SUSFS_SPOOF_UNAME` | y | 伪造 uname |
| `CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG` | y | 伪造 cmdline/bootconfig |
| `CONFIG_KSU_SUSFS_OPEN_REDIRECT` | y | 路径重定向 |
| `CONFIG_KSU_SUSFS_SUS_MAP` | y | 隐藏 maps 里的真实文件 |
| `CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS` | y | 从 kallsyms 隐藏 ksu/susfs 符号 |
| `CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER` | y | 隐藏指定 uid 的优先级调用 |
| `CONFIG_CRYPTO_LZ4K/LZ4KD`、`LZ4K/LZ4KD_COMPRESS/DECOMPRESS` | y | lz4k/lz4kd 算法 |
| `CONFIG_ZRAM` / `CONFIG_ZSMALLOC` | y（原为 m） | ZRAM 内置，不依赖厂商模块 |
| `CONFIG_ZRAM_DEF_COMP_LZ4KD` | y | 默认压缩算法 lz4kd |
| `CONFIG_TCP_CONG_BBR3` | y | BBR3 |
| `CONFIG_SCHED_BORE` | 已移除 | BORE 与 6.6.158 EEVDF 不兼容，已从构建中移除（见第六节） |
| `CONFIG_MQ_IOSCHED_ADIOS` / `DEFAULT_ADIOS` | y | ADIOS 并设为默认 |
| `CONFIG_KSM` | y | 同页合并（运行时默认关闭） |
| `CONFIG_PSI` / `CONFIG_MEMCG` | y（本来就有） | 供 lmkd 做内存压力判断 |
| `CONFIG_KSU_HACK_ARM64_BRANCH_LINK` / `KSU_TAMPER_SYSCALL_TABLE` | 关 | 与 SUSFS 互斥，SUSFS 走内联钩子 |
| `CONFIG_LOCALVERSION` | `-android15-8-susfs-full2-4k` | 版本串，避免重复拼接 |

---

## 三、原本就有、未改动

| 项 | 现状 |
|---|---|
| `CONFIG_PREEMPT`（完整抢占） | y |
| iocost（`CONFIG_BLK_CGROUP_IOCOST`） | y |
| MGLRU（`CONFIG_LRU_GEN` / `ENABLED`） | y / y |
| WireGuard | y |
| `CONFIG_SWAP` | y |
| F2FS 压缩（`CONFIG_F2FS_FS_COMPRESSION`） | y |
| F2FS ATGC | 已内置，用挂载参数 `atgc` 或 sysfs 开 |
| BFQ / Kyber / mq-deadline | y（与 ADIOS 并存） |
| 84 个基础补丁 | 全打（vermagic/CRC 绕过、单片配置、LTO 符号、79 条 stable 回补） |

---

## 四、打包 / 刷机

| 项 | 内容 |
|---|---|
| 安装器 | Wild Kernels AnyKernel3（`tools/` + `META-INF/` + core） |
| 刷入行为 | `split_boot` → 无 ramdisk 走 `flash_boot`，有则 `unpack_ramdisk + write_boot`；只换 boot 内核，保留原厂 ramdisk/dtb/vendor_boot，A/B 自动跟随 |
| 权限 | `update-binary` / `magiskboot` 强制 755 |
| 自检 | 构建时校验 `KSU/SUSFS/LZ4KD/BBR3/BORE/ADIOS/KSM`，缺一即失败 |

---

## 五、明确没做 / 不建议做

| 项 | 原因 |
|---|---|
| 关 `CONFIG_AUDIT` | 影响 SELinux 审计/denial 与部分 CTS，收益极低 |
| 关 `CONFIG_KALLSYMS` | SukiSU/BORE/SUSFS/厂商模块全依赖它；隐藏符号 SUSFS 已做 |
| `/proc/sys/vm/psi_memory` 调参 | 主线无此节点；PSI 阈值是 lmkd 用户态属性 |
| 全量 TCP 拥塞控制 | 目前只加 BBR3 |
| SSG 调度器 | 未移植（需 Samsung 6.6 源码适配） |

---

## 六、当前状态（2026-11-30 更新）

| 构建 | 基线 | 状态 |
|---|---|---|
| SUSFS 单版（`-android15-8-susfs-4k`） | 6.6.158 | ✅ 成功并验证 |
| SUSFS + lz4kd + BBR3（`-android15-8-susfs-full-4k`） | 6.6.158 | ✅ 成功 |
| SUSFS + lz4kd + BBR3 + ADIOS + KSM（`-android15-8-susfs-nobore-4k`） | 6.6.158 | ✅ **真机验证可开机**（推荐） |
| 上述 + BORE 3.2.9（`-android15-8-susfs-full2-4k` / `-bore329-`） | 6.6.158 | ❌ 开机死机/重启 |
| 上述 + BORE 5.x（CachyOS，`-bore530-`） | 6.6.158 | ❌ 补丁/编译失败，链接缺符号 |
| newbase（补丁集 84 → 4） | **6.6.163**（ACK `android15-6.6-lts`） | 🧪 构建/验证中 |

### BORE 结论

BORE 在 6.6.158 上不可用：

- **3.2.9**：14 个 hunk 成功 13 个，能编译；启用后开机死机/重启（EEVDF `avg_vruntime`/`place_entity` 基线不一致）
- **CachyOS 5.x**：补丁把 `sysctl_sched_min_base_slice`、`reweight_entity` 等定义放在 `fair.c`，跳过 `fair.c` 会链接失败；全量套用则 `nsecs_per_tick` 未定义、`#ifdef` 错位
- **决定**：BORE 从所有构建中移除，不再提供；`bootstrap-susfs-bore*` 系列 workflow 仅作历史记录，不要刷

### 6.6.163 新基线（进行中）

- 基线：ACK `android15-6.6-lts`（6.6.163）
- 只保留 4 个补丁：`0001` vermagic 绕过、`0002` LOCALVERSION、`0083` 单片配置（失败则自动生成）、`0084` ThinLTO 符号
- 跳过 `0003` 和 79 个 stable 回补（新基线已包含）
- 功能：SUSFS + lz4kd + BBR3 + ADIOS + KSM，**无 BORE**
- workflow：`bootstrap-susfs-newbase-ak3.yml`，版本串 `6.6.163-android15-8-susfs-newbase-4k`
