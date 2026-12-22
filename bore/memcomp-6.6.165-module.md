# Onyx 6.6.165-BuryKernel-3100 Memcomp 实验版 · 模块接入说明

目标分支 `memcomp-lab-6.6`，预期内核 `6.6.165-BuryKernel-3100-4k`。此文按内核源码编写，不能替代设备实测。

## ADIOS & kernel tuner

只做只读展示。保留现有 ZRAM 页面及 Android 启动配置，二者独立统计。不要把 Onyx 的压缩策略、UMMS、KCOMPRESSD、ZRAM 的开关或参数当成 Memcomp 的控制接口。不要为检测运行 swapoff、reset、重配 disksize 或触发回收。

| /sys/kernel/mm/memcomp/ 下的文件 | 解析方式 |
| --- | --- |
| compressor | 去掉行尾换行。默认 zstd，这是选择的算法名，单独读到名字不能证明初始化成功。 |
| stat | 按空白分隔的 3 个无符号十进制数，单位都是字节。依次为逻辑原始量（含零页）、压缩数据量、zsmalloc 池占用。池占用未计入全部元数据和工作区。 |
| user_events | 每行是键和值。evictions、refaults 为累计次数，evicted_pages、refault_pages 为累计页数。忽略未知键。 |

- 目录不存在时隐藏本卡片。拒绝读取时显示“无读取权限”，字段缺失或格式错误时显示“暂无数据”。不要写 0 代替错误值。
- 三项可读时显示“接口可用”。统计全零时显示“尚未观察到压缩”，不能判断禁用。逻辑量大于零或换出页数增加时才显示“已观察到压缩”。可选读取本次启动日志中的 `memcomp: using`，日志缺失不等同失败。
- 使用 64 位整数或 BigInt。逻辑量除以压缩量为压缩比，分母为零时显示 —。用 MiB 展示时除以 1048576。增量只比较同一次开机的数据，计数回退则重新采样。页面可见时每 3–5 秒读取一次即可。
- events、placement_events、admission_events、context_events、context_sources、execution_events 仅供可选调试。未开启 DEBUG_STATS 时可以缺失。
- 没有可写的 enable、限额或算法节点。`memcomp.compressor=` 是启动参数。不能通过模块热切换。需要退出实验时使用已验证的 #9 内核。

## 在设备上只读核对

```sh
uname -r
cat /proc/swaps
for f in compressor stat user_events; do
    cat "/sys/kernel/mm/memcomp/$f"
done
```

实现见补丁中的 mm/memcomp.c 的 stat_show、compressor_show、user_events_show、memcomp_sysfs_init 和 mm/memcomp/zero.h。ZRAM 默认 lz4kd，Memcomp 默认 zstd。不要合计两个后端的逻辑容量来推算剩余内存。
