# GKI 2.0 + SukiSU-Nova → AnyKernel3 刷机包

针对仓库 [fulu9178/gki-2.0-generic-kernel](https://github.com/fulu9178/gki-2.0-generic-kernel)
（GKI 2.0 / android15-6.6 / KMI 8 / 4K / 6.6.158 单片内核）集成
[SukiSU-Nova](https://github.com/SukiSU-Nova/SukiSU-Nova) 内置 root，并打成 AnyKernel3 zip。

---

## 当前状态（2026-11-30 更新）

### 推荐刷入的版本

| 版本 | 基线 | 内容 | 状态 |
|---|---|---|---|
| **nobore 版（推荐）** | 6.6.158 | SUSFS + lz4kd + BBR3 + ADIOS + KSM | ✅ 真机验证可开机 |
| **newbase 版（测试）** | 6.6.163（ACK `android15-6.6-lts`） | 同上，补丁集 84 → 4 | 🧪 构建/验证中 |
| SUSFS 单版 | 6.6.158 | 只有 root + SUSFS + KSM | ✅ 可开机 |

### BORE 的结论

BORE 在 6.6.158 上**不可用**：

- 3.2.9：能编译，启用后开机死机/重启（EEVDF 基线不匹配）
- CachyOS 5.x：补丁套不上，链接/编译报错
- 结论：BORE 已从所有构建中移除，不再提供

### 功能清单（nobore / newbase 通用）

- **Root**：SukiSU-Nova `builtin-new`（`CONFIG_KSU=y`）
- **隐藏**：SUSFS 全套（SUS_PATH / SUS_MOUNT / SUS_KSTAT / SPOOF_UNAME / OPEN_REDIRECT / SUS_MAP / HIDE_KSU_SUSFS_SYMBOLS / SPOOF_CMDLINE / PRIORITY_UID_FILTER）
- **ZRAM**：lz4k + lz4kd，默认 lz4kd；ZRAM / ZSMALLOC 内置
- **IO**：ADIOS 默认，保留 BFQ / Kyber / mq-deadline
- **网络**：BBR3；WireGuard 自带
- **内存**：KSM（默认关）、MGLRU、PSI/lmkd、iocost
- **CPU**：完整抢占 `PREEMPT=y`
- **文件系统**：F2FS 压缩 + ATGC（上游自带）

### 可用 workflow

| 文件 | 用途 |
|---|---|
| `bootstrap-susfs-nobore-ak3.yml` | 6.6.158 nobore（推荐） |
| `bootstrap-susfs-newbase-ak3.yml` | 6.6.163 新基线（补丁集 84→4） |
| `bootstrap-susfs-ak3.yml` | 6.6.158 纯 SUSFS |
| `bootstrap-susfs-full-ak3.yml` | 6.6.158 + lz4kd + BBR3 |
| `bootstrap-susfs-bore329-ak3.yml` / `-bore530-` / `-boretest-` | BORE 实验，已废弃，不要刷 |

> 以下第 0~9 节是最初接入 SukiSU 时的设计记录，部分内容（分支、版本串、补丁数量）已过时；
> 以本节和 `KERNEL-CHANGES.md` 为准。

---

## 0. 先说明一件事：为什么需要重新编译内核

SukiSU 不是纯用户态的 root。它必须在**内核里**注册 hook（`sys_enter` tracepoint + syscall 表重定向），
所以**只改 AK3 zip 是做不到的**，必须：

1. 在 ACK 源码里加入 SukiSU-Nova 的 `kernel/` 代码（`drivers/kernelsu`）；
2. 打开 `CONFIG_KSU=y`；
3. 重新编译 `Image`；
4. 再把新 `Image` 放进 AK3 zip。

本目录提供的是一条命令完成 1→4 的流水线。因为当前会话运行在 Windows 且没有 Linux 工具链/外网，
我无法在这里替你跑完 ARM64 内核编译，所以交付的是**可直接产出 zip 的构建与打包工程**：

- 想完全不动本地环境 → 用 **GitHub Actions**（第 2 节），跑完直接下 zip；
- 有 Linux / WSL → 用 **本地一条命令**（第 3 节），约 20~40 分钟。

---

## 1. 方案设计（为什么这样集成）

| 项 | 选择 | 说明 |
|---|---|---|
| SukiSU 分支 | `main`（v3.0.0 tag） | 靠 kprobe/kretprobe + `sys_enter` tracepoint 在运行时挂钩，**不需要改内核源码里的调用点**，最适合 GKI |
| 编译形态 | 内置 `CONFIG_KSU=y` | 本内核是单片（81 个 `=m` 改 `=y`），内置最干净；不需要 `kernelsu.ko`、不需要 LKM |
| 依赖配置 | `KPROBES` / `KRETPROBES` / `KALLSYMS` / `FTRACE_SYSCALLS` / `EXT4_FS` | ACK `gki_defconfig` 原本基本都满足，构建脚本会再显式打开并校验 |
| AK3 行为 | 只替换 `boot` 里的 kernel | `split_boot` 后：无 `ramdisk.cpio` 走 `flash_boot`，有则 `unpack_ramdisk + write_boot`；保留原厂 ramdisk / dtb / vendor_boot，A/B 自动跟随 slot |
| 安装器 | 内置 `ak3/template/` | 直接复用你提供的「已在 Turbo 4 Pro 刷成功」那个包的 `tools/` + `META-INF/` + `ak3-core.sh`，不联网、刷入行为一致 |
| 版本串 | 默认 `6.6.158-android15-8-ksu-4k` | 保留 `-android15-8`（KMI）和 `-4k`（页大小），用 `LOCALVERSION` 可改 |

内核侧改动只有三处，其余 84 个补丁、编译参数（ThinLTO + AutoFDO + CFI permissive）全部保持原样：

1. `drivers/kernelsu` → 软链到 `KernelSU/kernel`
2. `drivers/Makefile` 追加 `obj-$(CONFIG_KSU) += kernelsu/`；`drivers/Kconfig` 插入 `source "drivers/kernelsu/Kconfig"`
3. `arch/arm64/configs/gki_defconfig` 追加 `CONFIG_KSU=y`

> v3.0.0 的 Kconfig 依赖是 `KPROBES && EXT4_FS`，两者在 gki_defconfig 里本来就是 `=y`，所以不会动到 KMI。

---

## 1.5 你给的参考包分析（android15-6.6.158-2026-09-AnyKernel3.zip）

解包后实测：

| 项 | 参考包 | 你的仓库目标 |
|---|---|---|
| 内核串 | `6.6.158-lts-Elysia-V2`（clang 18 / r510928 构建） | `6.6.158-android15-8-ksu-4k`（clang 19） |
| root 方案 | **ReSukiSU-Ultra**（构建串 `ci-4517-40d22a55@ReSukiSU-Ultra`）+ KernelSU 内置钩子 | SukiSU-Nova `main` |
| 隐藏 | SUSFS **v2.3.0**（`CONFIG_KSU_SUSFS_*` 全开） | 不含 SUSFS |
| 安装器 | Wild Kernels 定制 AnyKernel3（`do.check_boot_version`、`keycheck`、`getevent`/`snapshotupdater` 等） | 已原样内置到 `ak3/template/` |

结论：

1. 它**不是你这个仓库编译出来的**（版本串、编译器、补丁集都不同），内核里装的是 ReSukiSU + SUSFS，不是 SukiSU-Nova；
2. 但它证明了三件事：Turbo 4 Pro 吃这种「只刷 boot」的 GKI AK3、6.6.158 GKI 能在这台机器开机、内置 KSU 类 root 可用；
3. 因此本工具包**已把它的安装器整套复用**（`ak3/template/`），`anykernel.sh` 也按它的行为对齐（`do.check_boot_version=0`、`keycheck.timeout=10`、ramdisk 分支、GKI 版本白名单）。这样唯一剩下的变量就只有「Image 里编的是哪家 root」。

> 想直接沿用参考包也行：它内置的 ReSukiSU 属于 SukiSU 系，配对应 Manager 能 root；但它不是你仓库那套 84 补丁的纯 GKI 内核，也不是 SukiSU-Nova 内核。

---

## 1.6 SUSFS 构建（可选）

默认包**不含** SUSFS。需要 SUSFS 时用另一条模式：

- 内核侧：SukiSU-Nova `builtin-new`（SUSFS 内联 hook 版，固定 commit `5a3ec41`）
- 隐藏侧：`susfs4ksu` 的 `gki-android15-6.6` 补丁（固定 commit `27dd26e1`），自动下载并 `patch -p1 --fuzz=3`
- 配置：`CONFIG_KSU_SUSFS=y` + `INLINE_HOOK=y` + SUS_PATH/SUS_MOUNT/SUS_KSTAT/SPOOF_UNAME/OPEN_REDIRECT/SUS_MAP/PRIORITY_UID_FILTER 全开

用法：

1. 上传新的 `gki-sukisu-ak3-overlay.zip`（覆盖旧文件）
2. 新建 `.github/workflows/bootstrap-susfs-ak3.yml`（内容见工具包）
3. 提交即自动构建，产物名 `gki-6.6.158-susfs-ak3`，内核版本串 `6.6.158-android15-8-susfs-4k`

风险：SUSFS 补丁是按 ACK 6.6 基线写的，套在你仓库 84 个补丁之后可能出现 fuzz 或冲突。第一次跑若在 `SUSFS 补丁应用失败` 处报错，把 `failed hunk` 那段日志发我，我按 6.6.158 手工适配。

> SUSFS 生效还需要在手机侧安装/运行 susfs4ksu 的 `ksu_susfs` 工具或模块来下发隐藏规则（内核只提供能力）。

---



## 2. 方式 A：GitHub Actions（推荐，零本地环境）

> **最省事版（只传 2 个文件）**：把 `gki-sukisu-ak3-overlay.zip` 传到仓库根目录，再新建
> `.github/workflows/bootstrap-sukisu-ak3.yml`（把工具包里同名文件内容粘进去，约 20 行），
> 然后 Actions → `bootstrap-sukisu-ak3` → Run workflow。它会在云端解压 overlay、装依赖、编译、打包。
> 首次默认关闭 AutoFDO（更快出结果）；要正式版把该文件里的 `USE_AFDO: "0"` 改成 `"1"` 再跑一次。

完整版（文件都在仓库里）：

1. 把本目录内容覆盖到你的仓库根目录（或直接解压 `gki-sukisu-ak3-overlay.zip`）：
   ```
   .gitattributes
   .github/workflows/build-sukisu-ak3.yml
   scripts/build-sukisu-ak3.sh
   scripts/integrate-sukisu.sh
   scripts/pack-ak3.sh
   scripts/verify-ak3.sh
   ak3/anykernel.sh
   ak3/banner
   ak3/template/          （内置 AnyKernel3 安装器 + tools，约 7MB）
   ```
2. 提交推送后：**Actions → build-gki-sukisu-ak3 → Run workflow**。
3. 参数（一般默认即可）：
   - `ksu_ref`：`v3.0.0`（与 Manager v3.0.0 对齐；也可填 `main` 追最新）
   - `localversion`：默认 `-android15-8-ksu-4k`
   - `kpm`：是否打开 SukiSU KPM
   - `no_afdo`：慢机器/想更快可勾上
4. 跑完在 **Artifacts → gki-6.6.158-sukisu-ak3** 下载 zip。
5. 刷入前自检（强烈建议）：
   ```bash
   bash scripts/verify-ak3.sh dist/AK3_GKI_....zip
   ```
6. 也可以打 tag 自动发 Release：
   ```bash
   git tag ak3-v1 && git push origin ak3-v1
   ```

> 云端构建已包含：清理磁盘（内核 LTO 需要 ~20GB）、加 16G swap（LTO+AutoFDO 峰值约 15GB）、
> 安装 LLVM 19/lld 19、pahole 等。首次约 60~90 分钟，4 核机器上属正常。

---

## 3. 方式 B：本地 Linux / WSL 一条命令

依赖（Ubuntu/Debian，clang 必须是 19，CFI type hash 与 clang 版本绑定）：

```bash
# 24.04 用 noble，22.04 把 noble 换成 jammy
wget -qO- https://apt.llvm.org/llvm-svn.asc | sudo gpg --dearmor -o /usr/share/keyrings/llvm.gpg
echo "deb [signed-by=/usr/share/keyrings/llvm.gpg] http://apt.llvm.org/noble/ llvm-toolchain-noble-19 main" \
  | sudo tee /etc/apt/sources.list.d/llvm19.list

sudo apt update
sudo apt install -y clang-19 lld-19 llvm-19 libclang-rt-19-dev \
  bc bison flex libssl-dev libelf-dev libncurses-dev dwarves zstd lz4 \
  cpio kmod rsync python3 zip unzip binutils
```

在仓库根目录执行（`ci-build.sh` 会自动装依赖 + 加 swap）：

```bash
bash scripts/ci-build.sh            # 或者只跑已装好依赖的情况：bash scripts/build-sukisu-ak3.sh -j4
```

产物：

```
dist/AK3_GKI_6.6.158-android15-8-ksu-4k_SukiSU-Nova_v3.0.0_<时间>.zip
dist/AK3_....zip.sha256
```

刷入前先自检：

```bash
bash scripts/verify-ak3.sh dist/AK3_GKI_....zip
```

如果你的机器内存 <16G，建议 `-j2`，或加 `--no-afdo`（更省内存、更快，性能略降）。

### 已经有 Image 了，只想重新打包

```bash
bash scripts/build-sukisu-ak3.sh --image ~/gki-kernel/common/out/arch/arm64/boot/Image
```

### 常用参数

| 参数 | 作用 |
|---|---|
| `-j N` | 并行数，默认 `nproc` |
| `--no-afdo` | 关闭 AutoFDO |
| `--kpm` | 打开 `CONFIG_KPM`（SukiSU KPM） |
| `--localversion S` | 改 `uname -r` 后缀，默认 `-android15-8-ksu-4k`，**务必保留 `-android15-8` 和 `-4k`** |
| `--clean` | 删除 `$GKI_ROOT/common` 与 `out/` 重建 |
| `--dist DIR` | 输出目录 |

环境变量：`GKI_ROOT`（默认 `~/gki-kernel`）、`KERNEL_SRC`、`OUT_DIR`、`KSU_REF`、`ACK_REPO`、`JOBS`。

### 复用你现有的构建环境

脚本会自动识别 `$GKI_ROOT/kbt/linux-x86/bin`（pahole/lz4/dtc）、`$GKI_ROOT/tools/lld19`、
`$GKI_ROOT/hosttools`（bison/flex/libelf），所以按 `scripts/README-build.md` 配好的机器可直接跑；
也可以用 `CLANG_PREFIX=/path/to/llvm-19/bin` 指定 clang。

---

## 4. 刷入（重要：先备份 boot）

### 4.1 备份

有 root（Magisk/KSU）时：

```bash
adb shell "su -c 'dd if=/dev/block/by-name/boot of=/sdcard/boot_backup.img'"
adb pull /sdcard/boot_backup.img
# A/B 设备当前 slot：
adb shell getprop ro.boot.slot_suffix     # 输出 _a 或 _b
```

没 root 就下载对应机型的官方固件包，解出 `boot.img` 备用。

### 4.2 三种刷法，任选其一

**① 自定义 Recovery（TWRP/OrangeFox）**：直接安装 AK3 zip。

**② SukiSU Manager**：`刷入/安装 → 选择本地 AnyKernel3 zip`（新版本 Manager 自带 AK3 刷写器）。

**③ fastboot（最稳，推荐先试）**：用仓库里的 `pack-boot.sh` 从 stock boot 生成新 boot 再刷：

```bash
# 生成新 boot.img（只替换内核、清 AVB）
./scripts/pack-boot.sh stock_boot.img \
  ~/gki-kernel/common/out/arch/arm64/boot/Image new_boot.img

fastboot flash boot new_boot.img        # 或 boot_a / boot_b
fastboot reboot
```

> 解锁 bootloader 是前提。若设备强校验 vbmeta，需要 `fastboot --disable-verity --disable-verification flash vbmeta vbmeta.img`
> （这一步会影响 OTA/部分功能，谨慎）。这个内核本身已经清掉了 boot 的 AVB 数据。
>
> 加入 SukiSU 后 Image 会比原来大 1~3MB。个别 boot 分区很紧的机型，优先用 fastboot 刷 boot.img：
> 空间不够时 fastboot 会明确报错，而 Recovery 里 dd 到分区可能静默截断。

### 4.3 首次开机

1. 安装 Manager：`SukiSU_Nova_v3.0.0_35000-arm64-v8a-release.apk`
   （[Release v3.0.0](https://github.com/SukiSU-Nova/SukiSU-Nova/releases/tag/v3.0.0)）。
2. 打开 Manager，状态应为 **工作中 / Working**。
3. 验证：

```bash
adb shell uname -r                                # 6.6.158-android15-8-ksu-4k
adb shell "zcat /proc/config.gz | grep CONFIG_KSU" # CONFIG_KSU=y
adb shell su -c id                                # uid=0(root)
adb shell dmesg | grep -iE 'ksu|kernelsu|hook_manager'
```

---

## 5. 回滚

```bash
fastboot flash boot boot_backup.img     # 或 boot_a / boot_b
fastboot reboot
```

Recovery 里也可以直接 restore 之前备份的 boot 分区。**不要**在 KSU 内核上再刷 Magisk（两者都改 ramdisk，会互相破坏）。

---

## 6. 排障

| 现象 | 可能原因 | 处理 |
|---|---|---|
| 卡开机动画 / 无限重启 | 内核与机型不匹配，或补丁没打全 | 回滚 boot；检查构建日志里 84 个补丁是否全部 `git am` 成功 |
| 开机正常，Manager 显示"未安装/不支持" | `CONFIG_KSU` 没生效（被 `olddefconfig` 丢弃），或内核/Manager 版本不匹配 | 看构建日志 `check_config` 的 `CONFIG_KSU=y`；把 `KSU_REF` 与 APK 版本对齐（v3.0.0） |
| 授权弹窗不出现、`su` 无反应 | `CONFIG_FTRACE_SYSCALLS` / `KPROBES` 没开，`sys_enter` tracepoint 没注册 | `dmesg | grep hook_manager`；构建脚本已强制打开这两项 |
| Wi-Fi/相机等 vendor 模块起不来 | vermagic/CRC 绕过补丁没生效 | 确认 `patches/0001` 已应用（本流程会全量打 84 个补丁） |
| 想装 LSPosed 等模块 | KSU 有自己的模块系统，不兼容 Magisk 模块 | 在 Manager 内安装 KSU 模块 |
| 需要更隐蔽（SUSFS） | `main` 分支**不含** SUSFS | 见第 7 节 |

抓日志：

```bash
adb shell dmesg | grep -iE 'ksu|kernelsu|hook_manager|kprobe'
adb shell su -c 'cat /proc/kallsyms | grep ksu_' | head
```

---

## 7. 边界说明（务必知道）

- **默认不含 SUSFS**：需要时用第 1.6 节的 `SUSFS=1` 模式（SukiSU `builtin-new` + susfs4ksu 内联 hook 补丁）。
  该模式补丁较大、可能需要按 6.6.158 手工适配，属于**实验性**，第一次构建不一定一次过。
- **不含 KPM**：默认关闭；需要时构建加 `--kpm`（`CONFIG_KPM=y`，会 select `KALLSYMS_ALL`，官方标注"可能影响稳定性"）。
- **LKM 模式不需要本包**：LKM 是给 stock GKI 内核用的（Manager 直接用预编译 `kernelsu.ko` 给 boot 打补丁）。
  你这个内核是自编译的，内置模式才是正路。
- **KMI 固定** `android15-6.6`：只适合 6.6 GKI 设备（Android 15 6.6 机型）。刷到别的 KMI 上大概率不开机。
- 内核源码 GPL-2.0，SukiSU-Nova 为 GPL-3.0；分发时保留相应 LICENSE。

---

## 8. 文件清单

```
.github/workflows/build-sukisu-ak3.yml   CI：云端编译 + 打包 + 发 Release
.github/workflows/bootstrap-sukisu-ak3.yml  只上传 overlay zip 时的启动工作流
.github/workflows/bootstrap-susfs-ak3.yml   SUSFS 模式构建工作流
scripts/build-sukisu-ak3.sh              主入口：ACK + 补丁 + SukiSU + 编译 + 打包
scripts/ci-build.sh                      CI/服务器环境准备（apt/LLVM19/swap）+ 调用主入口
scripts/integrate-sukisu.sh              只做 SukiSU 集成（幂等，可单独用）
scripts/pack-ak3.sh                      Image -> AnyKernel3 zip（默认用内置模板）
scripts/verify-ak3.sh                    刷入前自检 zip
ak3/anykernel.sh                         GKI 2.0 内核单刷脚本（boot / A-B / 保留 ramdisk）
ak3/banner                               刷机时显示的 banner
ak3/template/                            内置安装器：AnyKernel3 core + tools + META-INF
```

依赖的外部资源：

- ACK 源码：`https://android.googlesource.com/kernel/common` @ `448c303366032107c46d39006c8127a5ca967a26`
- SukiSU-Nova：`https://github.com/SukiSU-Nova/SukiSU-Nova` @ `v3.0.0`
- 安装器：`ak3/template/`（源自 osm0sis/AnyKernel3 的 Wild Kernels 定制版，GPL，随包附 LICENSE）
