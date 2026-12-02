# 6.6.163 plus-nothp 构建（BORE 默认开启）

BORE 补丁里只有一处决定默认值：`kernel/sched/fair.c` 的
`static int __read_mostly sched_bore;`（等于 0）。这一轮在应用补丁后把它改写成
`static int __read_mostly sched_bore = 1;`，于是**开机第一刻** `kernel.sched_bore` 就是 1，
不依赖模块或开机脚本。对照版仍是 `nobore`（不编 BORE），出问题时可以回退。

## 交付包内容（3 个仓库文件 + 说明）

```
.github/workflows/bootstrap-susfs-bore-eevdf-ak3.yml   两版矩阵：nobore / bore-default-on
bore/build-sukisu-ak3.sh                              新增 BORE_DEFAULT 开关
bore/collect-build.sh                                 支持 bore-default-on 变体校验
BORE-BUILD.md                                         本说明
```

`bore/` 下其余文件（`features.sh`、`integrate-sukisu.sh`、`source-manifest.py`、
`android15-6.6-bore.patch`、`erofs-zstd-6.6.patch`）**不用动**，沿用仓库里已有的版本。
`ak3/` 也不再需要提交：它本来就从 `gki-sukisu-ak3-overlay.zip` 解出来，工作流在解压后
用 `sed` 把模板里的 `6.6.158` 改成 `6.6.163`，刷机时屏幕上的 banner 不再误导。

## 版本串（两版不同，一眼分辨）

| 变体 | `uname -r` | BORE 默认 | 产物名 |
|---|---|---|---|
| `nobore` | `6.6.163-android15-8-susfs-newbase-plus-nothp-4k` | 无 BORE | `gki-6.6.163-plus-nothp-nobore` |
| `bore-default-on` | `6.6.163-android15-8-susfs-newbase-plus-nothp-boreon-4k` | **1（开机即开）** | `gki-6.6.163-plus-nothp-bore-default-on` |

两版都是 `FEATURES=3` + `SKIP_THP=1`：ZRAM 写回/多级压缩、CAKE/FQ/FQ_CODEL、
8 个额外 TCP 拥塞控制、F2FS LZ4HC/ZSTD、EROFS ZSTD，加上 SUSFS/lz4kd/BBR3/ADIOS/KSM。
也就是说 `bore-default-on` 这一版同时就是 plus-nothp 全量，不用再单独刷 plus-nothp 包。

## 操作步骤

1. 解压交付包，把 3 个文件按目录结构覆盖到仓库根目录，提交。
2. 仓库 **Actions** → 左侧 **GKI 6.6.163 plus-nothp (BORE 默认开启)** → **Run workflow**（分支 `main`）。
3. 两个任务并行跑，约 40–70 分钟。跑完下载 `gki-6.6.163-plus-nothp-bore-default-on`，
   取里面的 `AK3_GKI_6.6.163-plus-nothp-bore-default-on.zip` 刷机；
   `gki-6.6.163-plus-nothp-nobore` 留着备用。
4. 开机后确认：

```sh
su -c 'uname -r'                        # 应含 plus-nothp-boreon-4k
su -c 'cat /proc/sys/kernel/sched_bore' # 应为 1，不用任何脚本
```

`compare` 任务会校验：两版源码清单一致、各自 `kernel.release` 符合上表、
最终 `.config` 除 `CONFIG_SCHED_BORE` 外完全相同。这个任务失败不影响产物下载。

## 回退

- 临时关 BORE：`su -c 'echo 0 > /proc/sys/kernel/sched_bore'`（重启恢复为 1）。
- 永久关：用调校模块的 BORE 开关关掉（模块会存 `BORE=0`，开机时写回）。
- 彻底不要 BORE：刷 `nobore` 那版。

## 校验点（CI 内已自动执行）

- 应用补丁后 `fair.c` 里确实是 `static int __read_mostly sched_bore = 1;`，改不到直接失败
- `CONFIG_SCHED_BORE=y` 且在最终配置里
- Image 内含 `sched_bore` sysctl 节点
- Image 内嵌配置与 `kernel.config` 逐项一致
- AK3 包内 Image 与编译输出逐字节一致
- AK3 模板 banner / kernel.string 已是 6.6.163
