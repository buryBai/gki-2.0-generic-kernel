# 构建流程与 BORE 默认开启说明

本文对应工作流 `.github/workflows/bootstrap-susfs-bore-eevdf-ak3.yml`
（Actions 里显示为 **GKI 6.6.163 plus-nothp (BORE 默认开启)**）。

---

## 一、为什么需要「编译默认值」

BORE 补丁在 `kernel/sched/fair.c` 里只声明了：

```c
static int __read_mostly sched_bore;
```

默认值就是 0，所以「编进内核」和「开机启用」是两件事。想让 BORE 在开机第一刻生效，
只有两条路：

| 方案 | 生效时机 | 缺点 |
|---|---|---|
| 开机脚本 / Magisk 模块写 `/proc/sys/kernel/sched_bore` | `post-fs-data` 或 `boot_completed` 之后 | 有几十秒到 1 分钟的窗口是关的；依赖模块存在 |
| **改编译默认值**（本项目采用） | 内核初始化即为 1 | 需要重新编译 |

构建时在应用补丁后执行：

```bash
sed -i 's/^static int __read_mostly sched_bore;$/static int __read_mostly sched_bore = 1;/' \
    "$KERNEL_SRC/kernel/sched/fair.c"
grep -Fxq 'static int __read_mostly sched_bore = 1;' "$KERNEL_SRC/kernel/sched/fair.c" \
    || die "BORE 默认值改写失败：fair.c 里没找到 sched_bore 定义"
```

改不到就 **直接失败退出**，不会静默产出一个「号称默认开、其实没改」的包。

---

## 二、两个变体

| 变体 | `LOCALVERSION` | `FEATURE_BORE` | `BORE_DEFAULT` | BORE 默认 |
|---|---|---|---|---|
| `nobore` | `-android15-8-susfs-newbase-plus-nothp-4k` | 0 | 0 | 无 BORE |
| `bore-default-on` | `-android15-8-susfs-newbase-plus-nothp-boreon-4k` | 1 | **1** | **1（开机即开）** |

两版版本串故意不同：`uname -r` 一眼就能分辨刷的是哪个，AK3 包名也不同。

---

## 三、构建流程

```
1  checkout 仓库
2  校验并解压 gki-sukisu-ak3-overlay.zip（取出 scripts/ 与 ak3/）
3  用 bore/ 下的脚本覆盖 scripts/ 里的同名文件
4  把 ak3/banner、ak3/anykernel.sh 里的 6.6.158 改写成 6.6.163 并校验
5  安装 clang-18 / lld-18 / dwarves 等依赖
6  拉取 ACK android15-6.6 @ 75935bb8（浅取；失败回退 gitiles 归档）
7  只应用 patches/0001、0002、0083、0084（0001/0083 打不上有兜底）
8  集成 SukiSU-Nova + SUSFS + lz4kd + BBR3 + ADIOS（integrate-sukisu.sh）
9  FEATURES>=3 时应用 EROFS ZSTD 回补 bore/erofs-zstd-6.6.patch
10 记录源码树快照 evidence/common-source.txt（此时还没打 BORE）
11 FEATURE_BORE=1 时应用 BORE 补丁；BORE_DEFAULT=1 时改写默认值
12 gki_defconfig → scripts/config 逐项开功能 → olddefconfig → 逐项校验 → 编译 → 校验 Image → 打 AK3
```

`bore/collect-build.sh` 随后归档证据（Image / vmlinux.xz / kernel.config / kernel.release /
provenance.txt / SHA256SUMS）并做二次校验。

---

## 四、关键环境变量

| 变量 | 本工作流取值 | 说明 |
|---|---|---|
| `ACK_COMMIT` | `75935bb8…` | 固定 ACK 6.6.163 提交 |
| `KSU_REF` | `5a3ec414…` | SukiSU-Nova builtin-new |
| `SUSFS_REF` | `27dd26e1…` | susfs4ksu |
| `LZ4K_RAW` | `4ee085a3…/other/zram` | lz4k / lz4kd |
| `BBR3_PATCH_URL` | `70c394f1…/bbrv3/…` | BBR3 |
| `ADIOS_PATCH_URL` | `21a2f5a…p` | ADIOS |
| `FEATURES` | `3` | ZRAM 写回/多级压缩、CAKE/FQ/FQ_CODEL、8 种 CC、F2FS LZ4HC/ZSTD、EROFS ZSTD |
| `SKIP_THP` | `1` | 不改 THP |
| `FEATURE_BORE` | `0` / `1` | 是否编 BORE |
| `BORE_DEFAULT` | `0` / `1` | 是否把 `sched_bore` 初值改成 1 |
| `LOCALVERSION` | 按变体 | 见上表 |
| `NEW_BASE` | `1` | 只打 4 个补丁 |
| `USE_AFDO` | `0` | 关 AutoFDO |
| `JOBS` | `4` | runner 内存有限 |

---

## 五、校验点

### 构建期（`build-sukisu-ak3.sh`）

- 配置逐项 grep：KSU / SUSFS / LZ4KD / BBR3 / ADIOS / KSM / CAKE / 8 种 CC / ZRAM / F2FS / EROFS ZSTD / ZSTD_DECOMPRESS，缺一即失败
- Image 内搜 `sched_bore`、`lz4kd`、`bbr3`、`susfs` 字符串
- `vmlinux` 里 `ksu_*` 符号数 > 0
- `BORE_DEFAULT=1` 时 `fair.c` 必须已被改写

### 归档期（`collect-build.sh`）

- `ARM64` Image 头魔数、`kernel.release` 以 `6.6.163-` 开头、Image 内含 `Linux version <release>`
- `bore-default-on` 变体额外校验 `fair.c` 是 `= 1;`、`CONFIG_SCHED_BORE=y`
- Image 内嵌 IKCONFIG 与 `kernel.config` 逐项一致
- AK3 内 `Image` 与编译输出逐字节一致、关键文件有可执行位、zip 无损坏

### 交叉比对（`compare`）

- 两版 `common-source.txt` 一致
- 各自 `kernel.release` 与上表一致
- 最终 `.config` **除 `CONFIG_SCHED_BORE` 与 `CONFIG_LOCALVERSION` 外逐行相同**

> `CONFIG_LOCALVERSION` 必须排除：两版版本串故意不同，如果把它算进比对，这个任务会必然失败。
> `compare` 只是门禁，失败不影响产物下载。

---

## 六、产物

每个变体的 Artifacts 包含：

```
AK3_GKI_6.6.163-plus-nothp-<variant>.zip   刷机包
Image                                      原始内核镜像
vmlinux.xz                                 压缩的 vmlinux（备查符号）
vmlinux-header.txt                         readelf 头（确认 AArch64）
kernel.config                              最终 .config
kernel.release                             版本串
build.log                                  完整构建日志
provenance.txt                             输入清单 + 补丁哈希 + 工具链版本 + 仓库提交
common-source.txt                          打 BORE 前的源码树快照
SHA256SUMS                                 以上文件的校验和
```

---

## 七、常见失败与排查

| 现象 | 原因 | 处理 |
|---|---|---|
| `Prepare pinned build inputs` 失败 | 仓库根目录 `gki-sukisu-ak3-overlay.zip` 被改动 | 重新上传原文件（SHA-256 `ee91800d…`） |
| `BORE 默认值改写失败` | overlay 里的 BORE 补丁版本与脚本不匹配 | 检查 `bore/android15-6.6-bore.patch` 是否被换过 |
| `SUSFS 补丁应用失败` / HTTP 429 | GitLab 限流 | 重试；`integrate-sukisu.sh` 已内置归档下载 + 重试 |
| 配置校验失败（缺某项） | `scripts/config` 的依赖项没满足 | 看日志里 `缺失 CONFIG_xxx=y`，补依赖或调整 `FEATURES` |
| `compare` 红 | 版本串或源码清单不一致 | 看 `Compare final configs and toolchain` 日志，通常是被 `CONFIG_LOCALVERSION` 之类的新差异触发 |

---

## 八、本地复现（可选）

```bash
sudo apt-get install -y build-essential bc bison flex libssl-dev libelf-dev \
  libncurses-dev clang-18 lld-18 llvm-18 dwarves zstd lz4 cpio kmod rsync zip unzip patch xz-utils

export ARCH=arm64 LLVM=1
export CLANG_PREFIX=/usr/lib/llvm-18/bin
export ACK_COMMIT=75935bb82f02aecb14e6ff43ac03116b7a6a4242
export KSU_REF=5a3ec4145059ed2c4f22c70a16a28a616e104c33
export SUSFS_REF=27dd26e169d1ccec7b4d48bb2d157aaa90bb18a5
export NEW_BASE=1 FEATURES=3 SKIP_THP=1 SUSFS=1 USE_AFDO=0 JOBS=4
export FEATURE_BORE=1 BORE_DEFAULT=1
export LOCALVERSION=-android15-8-susfs-newbase-plus-nothp-boreon-4k
export GKI_ROOT=$PWD/.gki-bore-on DIST_DIR=$GKI_ROOT/dist

# 先按工作流准备好 scripts/ 与 ak3/（从 overlay 解出，再覆盖 bore/ 里的脚本）
bash scripts/build-sukisu-ak3.sh
VARIANT=bore-default-on bash bore/collect-build.sh
```

需要约 40 GB 磁盘、16 GB 内存；runner 上 `JOBS=4` 是内存与速度的折中。

---

## 九、回退

| 目标 | 做法 |
|---|---|
| 临时关 BORE | `su -c 'echo 0 > /proc/sys/kernel/sched_bore'`（重启恢复 1） |
| 永久关（保留内核） | 用调校模块的 BORE 开关关掉，模块会存 `BORE=0` 并在开机时写回 |
| 彻底不要 BORE | 刷 `nobore` 变体 |
| 回到上一版内核 | `fastboot flash boot boot_backup.img`（A/B 两个槽都刷） |
