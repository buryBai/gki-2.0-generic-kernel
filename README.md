# GKI 6.6.165 BuryKernel 方案与脚本参考

本仓库公开提供 Linux 6.6.165 内核方案说明、自动化脚本、补丁与配置参考。仓库中不存放内核镜像成品、APK 或第三方模块安装包。构建输出应保存在本地或独立的构建环境中。

## 基线

- AOSP ACK `android15-6.6-lts`
- Linux `6.6.165`
- ARM64、Android 15 KMI 8、4K 页、单片内核
- 版本标记 `6.6.165-BuryKernel-3100-4k`
- 目标设备验证记录为 Redmi Turbo 4 Pro（onyx，SM8735）搭配 X-MiPort 18pm 移植 ROM

其他设备、ROM 和外设组合需要单独验证。GKI/KMI 与页大小相同只能说明基础条件相符。

## 方案组成

| 子系统 | 配置与实现参考 |
|---|---|
| CPU 调度 | BORE 4.1.1 默认开启，HMBIRD 内核代码存在，运行时默认关闭 |
| I/O 调度 | ADIOS 4 已编入，可运行时选择 |
| 内存 | Memcomp、MGLRU、DAMON 冷页回收与 Onyx 策略，KSM 扫描器移除 |
| 透明大页 | THP 默认策略为 `madvise` |
| ZRAM | lz4k/lz4kd、写回与多级压缩配置 |
| 文件系统 | F2FS LZ4HC/ZSTD、节点缓存和统计，EROFS ZSTD 与 I/O 统计 |
| 网络 | BBR3、CAKE/FQ/FQ_CODEL 与额外拥塞控制 |
| GKI | Android 15 KMI 8、4K 页、ThinLTO、ACK AutoFDO |
| Root 与隐藏 | SukiSU-Nova、SUSFS 集成参数与来源记录 |

完整补丁说明见 [KERNEL-CHANGES.md](KERNEL-CHANGES.md)。BORE 参数与行为见 [BORE-BUILD.md](BORE-BUILD.md)。

## 目录内容

- `bore/` 保存内核补丁、集成脚本、构建记录与 KMI/AutoFDO 检查工具
- `patches/` 仅保留当前 6.6 构建脚本调用的四个基础补丁
- `onyx-fengchi-check/` 保存 HMBIRD KMI 对照脚本与参考数据
- `scripts/pack-ak3.sh` 保存打包自动化脚本，运行时可从 AnyKernel3 上游获取模板
- `ak3/` 保存本项目的文本安装配置与 banner
- `LICENSE` 保存项目许可证

GitHub Actions 工作流和构建所需的 overlay 压缩包没有放在这个公开仓库中。脚本产生的 `Image`、AK3 ZIP、日志和检查报告属于构建输出，应放在仓库目录之外。

## 构建脚本参考

主要构建脚本为 `bore/build-bore411-adios4.sh`。它使用固定 ACK 提交、基础补丁队列、BORE/ADIOS/HMBIRD/Onyx 补丁和配置完成构建。具体变量、补丁顺序与验证要求请先查看脚本和 [KERNEL-CHANGES.md](KERNEL-CHANGES.md)。

`bore/collect-bore411-adios4.sh` 会检查 Image、配置、KMI、AutoFDO 与打包结果。`scripts/pack-ak3.sh` 在需要时从 AnyKernel3 上游获取模板，脚本生成的刷机 ZIP 不保存在本仓库。

构建环境需要 Linux、ARM64 内核工具链依赖、Clang/LLD、`dwarves`、Python 3、Git、zip/unzip 和网络访问。当前完整构建工作流由独立构建环境维护。

## HMBIRD 运行核对

Onyx 设备运行后可查看以下节点：

```sh
adb shell "su -c 'cat /proc/hmbird_sched/scx_enable'"
adb shell "su -c 'cat /proc/hmbird_sched/hmbird_preempt_policy'"
adb shell "su -c 'cat /proc/hmbird_sched/yield_opt'"
```

`scx_enable` 返回 `1` 表示已启用，`0` 表示已关闭。使用前需要确认内核配置和 Kernel Tuner 接口匹配。

## 来源与许可

本项目包含 GPL-2.0 内核补丁与工具。外部组件来源和固定版本记录在 `bore/onyx-public-sources.md`、`bore/memcomp-6.6-porting-status.md` 和对应脚本中。公开仓库的清理不会改变各组件原有许可证条件。