# Onyx 6.6.163 公开源码构建

构建基于 BORE 4.1.1、ADIOS 4.0.0-rc1 和 HMBIRD 组合内核 `#3`。目标是 Redmi Turbo 4 Pro（Onyx SM8735）的 X-MiPort OS4.0.36，使用 Android 15 KMI 8、4 KiB 页和原厂 DTBO。新构建的 `/proc/version` 含 `gki@gki-bore411-adios4-hmbird` 和 `#4 SMP`。[固定 ACK 源码](https://github.com/unmoved21/android_kernel_xiaomi_onyx/commit/75935bb82f02aecb14e6ff43ac03116b7a6a4242) · [组合版 #3](https://github.com/buryBai/gki-2.0-generic-kernel/actions/runs/49488858805)

## 已接入

- THP 开机默认 `madvise`。配置要求 `CONFIG_TRANSPARENT_HUGEPAGE_MADVISE=y`。[固定 ACK 的 THP 文档](https://github.com/unmoved21/android_kernel_xiaomi_onyx/blob/75935bb82f02aecb14e6ff43ac03116b7a6a4242/Documentation/admin-guide/mm/transhuge.rst)
- 关闭 KSM 扫描器。兼容补丁保留 `mm_struct` 的原 KSM 字段、VM 事件编号、xxHash 和原 `ksm_madvise` 导出。`ksm_madvise` 使用 ACK 在关闭 KSM 时的无操作语义。[KSM 源码](https://github.com/unmoved21/android_kernel_xiaomi_onyx/blob/75935bb82f02aecb14e6ff43ac03116b7a6a4242/mm/ksm.c) · [ACK 关闭 KSM 时的定义](https://github.com/unmoved21/android_kernel_xiaomi_onyx/blob/75935bb82f02aecb14e6ff43ac03116b7a6a4242/include/linux/ksm.h)
- 内置 Linux DAMON_RECLAIM，用于后台冷页回收和按空闲内存比例触发的三档水位。运行默认关闭。`enabled`、`min_age`、`quota_ms`、`quota_sz` 和三个 `wmarks_*` 阈值位于 `/sys/module/damon_reclaim/parameters/`。系统全局 `vm.watermark_scale_factor` 和 `vm.watermark_boost_factor` 使用现有 ACK 接口。[DAMON 使用说明](https://github.com/unmoved21/android_kernel_xiaomi_onyx/blob/75935bb82f02aecb14e6ff43ac03116b7a6a4242/Documentation/admin-guide/mm/damon/reclaim.rst) · [VM sysctl 参考](https://github.com/unmoved21/android_kernel_xiaomi_onyx/blob/75935bb82f02aecb14e6ff43ac03116b7a6a4242/Documentation/admin-guide/sysctl/vm.rst)
- EROFS 统计在原压缩读取 BIO 提交和完成点累计 BIO 数、提交字节、完成数和失败数。读取 `/sys/fs/erofs/<id>/iostat`。同时保留现成的 `CONFIG_F2FS_IOSTAT=y`，F2FS 的每挂载点接口可按需启用。[EROFS 公开读取路径](https://github.com/unmoved21/android_kernel_xiaomi_onyx/blob/75935bb82f02aecb14e6ff43ac03116b7a6a4242/fs/erofs/zdata.c) · [F2FS I/O 统计](https://github.com/unmoved21/android_kernel_xiaomi_onyx/blob/75935bb82f02aecb14e6ff43ac03116b7a6a4242/fs/f2fs/iostat.c)
- 风驰由内核和 ADIOS Tuner v2.21 默认保持关闭。模块在完成开机和解锁后允许手动开启，用后台服务喂心跳。组合内核的关闭走重启，游戏自动启停待真机确认可安全关闭后再接入。[SM8735 公开供体](https://github.com/Numbersf/SCHED_PATCH/tree/sm8735) · [OnePlusOSS 头文件](https://github.com/OnePlusOSS/android_kernel_common_oneplus_sm8735/blob/fccf001b009dd3887b57f9af284376f90697885e/include/linux/sched/hmbird.h)

## 尚未接入

- 小米公开异步回收依赖旧 LRU 的失败 folio 交接。当前默认 MGLRU 绕过该交接，供体的私用 folio 标志也缺少目标页分配器的清理保证。[MiCode 异步回收](https://github.com/MiCode/Xiaomi_Kernel_OpenSource/blob/58e48d87fdc02f1e2978547f75ea524962217cc5/drivers/staging/mi_async_reclaim/mi_async_reclaim.c) · [旧 LRU 交接点](https://github.com/unmoved21/android_kernel_xiaomi_onyx/blob/75935bb82f02aecb14e6ff43ac03116b7a6a4242/mm/vmscan.c#L2765-L2769) · [MGLRU 回收路径](https://github.com/unmoved21/android_kernel_xiaomi_onyx/blob/75935bb82f02aecb14e6ff43ac03116b7a6a4242/mm/vmscan.c#L5457-L5498)
- 小米专用频率桥接、低延迟内存、全局水位和增强 I/O 未找到足以针对这套 6.6.163 移植并核对授权的完整实现。公开树中的 WALT 和 CPUFreq 接口可用于观察现有策略。[MiCode Onyx 树](https://github.com/MiCode/Xiaomi_Kernel_OpenSource/tree/58e48d87fdc02f1e2978547f75ea524962217cc5) · [CPUFreq 文档](https://github.com/unmoved21/android_kernel_xiaomi_onyx/blob/75935bb82f02aecb14e6ff43ac03116b7a6a4242/Documentation/admin-guide/pm/cpufreq.rst)
- 公开 MEMCOMP RFC 以 6.12 为基线，涉及替换 ZRAM/ZSWAP，作者随后撤回了系列。UMMS 缺少对应的可核验移植源。公开 KCOMPRESSD 提案涉及 swap、块设备与 ZRAM 接口。公开 F2FS 节点缓存 RFC 依赖较新的 F2FS 元数据缓存。本构建压缩路径采用现有 ZRAM + LZ4KD。[MEMCOMP RFC](https://patchew.org/linux/20261116110122.309748-1-nakixii@gmail.com/) · [KCOMPRESSD 提案](https://lkml.iu.edu/hypermail/linux/kernel/2503.0/10818.html) · [F2FS 节点缓存 RFC](https://lkml.iu.edu/hypermail/linux/kernel/2609.3/11615.html)

## 构建和核验

1. 保留 CI 包内的路径，将文件提交到现有内核仓库。
2. 在 Actions 运行 **GKI 6.6.163 BORE 4.1.1 + ADIOS4 + Onyx public options**。它会调用组合构建工作流。
3. 提供完整的 `gki-6.6.163-bore411-adios4-hmbird-public` Actions 产物。先对照 CI 的 SHA256、Image 配置和原 AK3 vmlinux 符号，再从组合版 `#3` 比较调度和内存结构 BTF。通过后准备临时启动镜像。
