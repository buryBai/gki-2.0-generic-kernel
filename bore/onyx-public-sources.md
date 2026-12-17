# Onyx 6.6.163 公开源码构建 #6

将包内文件按原路径更新到 `buryBai/gki-2.0-generic-kernel`。本包以已通过 CI 的 #5 源提交 `7550e59d53a2863fbab41d6fdf28e72cdcf95602` 为基线。在 Actions 手动运行 **GKI 6.6.163 BORE 4.1.1 + ADIOS4 + Onyx public #6 (HMBIRD stability)**。内核版本后缀保持 `6.6.163-android15-8-bore411-adios4-4k`，构建编号为 `#6`。

构建需要通过 `onyx_autofdo=PASS`、`onyx_public_config=PASS`、`onyx_public_image_markers=PASS` 和 `ak3_kmi_regression_check=PASS` 才会上传完整产物 `gki-6.6.163-bore411-adios4-hmbird-public`。构建产物附 `onyx-autofdo.txt`、`onyx-kmi.txt` 和 `SHA256SUMS`。若 Actions 失败，先看同名日志产物。

- **风驰稳定性候选**。看门狗发现异常后只提交一次，经 IRQ work 唤醒原生 FIFO 退出线程，减少对普通工作队列的依赖。系统挂起前先交回原生调度并释放风驰的 CPU 热插拔限制，唤醒后保持关闭；若一秒内没确认交接，取消本次挂起。默认关闭，未做真机长测。
- **AutoFDO**。使用固定 [ACK 6.6.163 源树](https://github.com/unmoved21/android_kernel_xiaomi_onyx/commit/75935bb82f02aecb14e6ff43ac03116b7a6a4242) 自带的 [ARM64 profile](https://github.com/unmoved21/android_kernel_xiaomi_onyx/tree/75935bb82f02aecb14e6ff43ac03116b7a6a4242/android/gki/aarch64/afdo)，SHA-256 为 `2aa4fc6ef2ff1b886e646ed29fb53a524b77b9ed74ff862bed880a1832ff7d3f`。训练样本来自 Pixel 10 的 6.6.144。CI 检查 Clang 的样本参数和 ThinLTO 的链接参数。Onyx 的性能收益需要实测。
- **调度与内存默认项**。HMBIRD 默认关闭。MGLRU 编译开启并在启动时默认启用，THP 默认 `madvise`。KSM 扫描器及其跟踪点已从构建移除，保留结构布局、VM 计数器编号、xxHash 与 `ksm_madvise` 兼容导出，CRC 为 `0x991af594`。
- **冷页回收与水位**。复用 Linux DAMON_RECLAIM，支持按空闲内存的三档水位、最小冷页时间和回收限额启动。内置的 `vm.watermark_scale_factor`、`vm.watermark_boost_factor` 和 PSI 也可继续使用。[DAMON 参数文档](https://github.com/unmoved21/android_kernel_xiaomi_onyx/blob/75935bb82f02aecb14e6ff43ac03116b7a6a4242/Documentation/admin-guide/mm/damon/reclaim.rst)
- **EROFS 与 I/O 统计**。每个 EROFS 挂载点在 `/sys/fs/erofs/<id>/iostat` 提供压缩读 BIO 提交数、字节数、完成数和失败数。F2FS 保留原有 `CONFIG_F2FS_IOSTAT=y`。

本包使用公开内核接口实现表中的替代功能。各控制默认关闭，使用 root 写入。Lunar 和小米专有版本的接口、行为和性能仍有差异。

| 功能 | 开关或接口 | 行为 |
|---|---|---|
| Lunar VFAS、Render Hint 的公开替代 | `/sys/kernel/onyx/render_hint` 接收 `TID CPU忙碌微秒 帧预算微秒`，写 `0` 清除 | 由用户态实际渲染器或性能服务提交帧数据。按负载调整该线程所在 CPU 策略的频率下限。单策略请求在约 16–200 ms 后过期，需要用户态提供持续的反馈 |
| 小米频率桥接的公开替代 | `/sys/kernel/onyx/freq_floor` 接收 `CPU kHz 毫秒`，写 `0` 清除 | 通过 Linux CPUFreq QoS 请求频率下限，最长保持 250 ms。驱动和温控继续管理频率上限 |
| 小米异步回收的公开实现 | `/sys/kernel/onyx/async_reclaim`，写 `1` 开启，`0` 关闭 | kswapd 可移交少量锁竞争的干净文件缓存页，最多 64 页。MGLRU 和传统 LRU 共用此路径。后台重试保留引用检查，不适合重试的页放回 LRU。[MiCode 公开参考实现](https://github.com/MiCode/Xiaomi_Kernel_OpenSource/blob/58e48d87fdc02f1e2978547f75ea524962217cc5/drivers/staging/mi_async_reclaim/mi_async_reclaim.c) |
| 冷页回收 | `/sys/module/damon_reclaim/parameters/` | 设置 `min_age`、`quota_ms`、`quota_sz` 和 `wmarks_*` 后，用 `enabled` 启停 |
| 低延迟内存、全局水位策略 | `/sys/kernel/onyx/headroom_bp`，接受 `0–50` | 按有效页数的万分比抬高低水位和高水位，使 kswapd 提早工作。最低水位照旧。写 `0` 恢复原水位计算 |
| KCOMPRESSD 的公开替代 | `/sys/module/page_io/parameters/onyx_kcompressd`，写 `Y/N` | 将 kswapd 的小页 ZRAM 写入提交到工作队列，最多 32 个在途工作项，压力过大时走原路径 |
| MEMCOMP/UMMS 的公开替代 | `/sys/block/zramN/onyx_repack` 接收 `起始槽位 槽位数`，每次最多 4096 槽 | 复用 ZRAM 槽位和 zsmalloc，为已标记 idle 的页面尝试次级压缩。有现成次级算法时沿用，空缺时尝试 Zstd。由用户态按需触发 |
| F2FS 节点缓存 | `/sys/module/f2fs/parameters/onyx_node_cache`，写 `Y/N` | 最多记住 256 个现有节点页，4 KiB 页配置下约 1 MiB。命中时仍校验节点编号和校验和，内存压力或卸载时释放引用 |
| 小米增强 I/O 的公开替代 | 活跃的 `render_hint` 同时为目标进程的 F2FS 需求读提供短时 I/O 提示 | 为普通优先级的请求设置 BE 0，ADIOS 可读取这个级别计算权重。原有 RT/IDLE 及块 cgroup 策略照常生效 |

`/sys/kernel/onyx/status` 可查看近期帧反馈、频率下限以及异步回收计数。手动 CPU 频率请求与帧反馈共用一个活动频率策略。

本地检查覆盖了补丁严格应用、GitHub Actions 语法、改动单元的 ARM64 编译和 AutoFDO ThinLTO 局部链接。已复算 KSM 兼容导出和变更单元中的 57 条导出 CRC。完整的 Linux LLVM 18 构建、KMI 验证和 Onyx 真机测试还需运行。
