# BORE 4.1.1 构建说明

当前构建使用 Linux 6.6.165、ARM64、Android 15 KMI 8 与 4K 页。BORE 补丁为 `bore/bore-4.1.1-ack-6.6.patch`，初始适配 ACK 6.6.163，并在固定的 ACK 6.6.165 差异合入后应用。

构建入口为 `bore/build-bore411-adios4.sh`。在 Actions 选择 **Onyx GKI 6.6.165 public 8**，使用分支 `onyx-6.6.165`。成功后下载 `gki-6.6.165-bore411-adios4-hmbird-public`，其中 `AK3_GKI_*.zip` 用于刷机。[工作流](.github/workflows/onyx-6.6.165.yml)

初始 ACK 为 `75935bb82f02aecb14e6ff43ac03116b7a6a4242`，目标 ACK 为 `212c9ae8e217ddecb897bcd3d994c564b3103e97`。当前配置包含 ACK AutoFDO、默认启用的 MGLRU、THP `madvise` 和移除 KSM 扫描器。

## 与旧版精简补丁的区别

仓库里还留着早期的 `bore/android15-6.6-bore.patch`（179 行，自维护的 3.2.9 精简移植），
以及 `bootstrap-sufs-bore329-ak3.yml` / `bootstrap-sufs-bore530-ak3.yml` 两条旧构建线，（工作流已删）
**都不是当前版本**，仅作参考。

| 项 | 旧版（3.2.9 精简移植） | 4.1.1（当前） |
|---|---|---|
| 补丁 | `android15-6.6-bore.patch`，179 行 | `bore-4.1.1-ack-6.6.patch`，862 行 |
| sysctl | 只有 `sched_bore` | 8 个，见下表 |
| 罚分等级 | `BORE_MAX_SCORE 6`（实际到 5） | `MAX_BURST_PENALTY = 39<<2`，`slice_score` 0–39 |
| burst 窗口 | clamp 到 64 ms | 无上限 |
| fork 继承 | 无 | 有（child_burst 缓存 + atavistic 拓扑继承） |
| 平滑 | 单一路径 | 上行 / 下行两个独立开关 |
| 实现位置 | 仅在 `update_curr()` 里给 vruntime 乘系数 | `scale_slice` / `unscale_slice` 进 `__calc_delta`，权重、时间片、deadline、avg_vruntime 记账都动 |

实现位置的变化是关键：旧版是在 EEVDF 之外额外挂一个系数；4.1.1 把罚分真正织进
EEVDF 的记账里（时间片缩放、权重反缩放、罚分变化时按新旧分数比重算剩余 deadline、
`avg_vruntime` 重新记账），行为耦合更深，也更容易和 Android 的 uclamp / cpuset 产生交互。

## KABI 占用

`struct sched_entity` 的 4 个 KABI 预留槽位**全部使用**：

```
ANDROID_KABI_USE(1, u64 burst_time);
ANDROID_KABI_USE(2, struct { u8 prev_burst_penalty; u8 curr_burst_penalty;
                            u8 burst_penalty; u8 slice_score;
                            u8 child_burst; u16 child_burst_cnt; });
ANDROID_KABI_USE(3, u64 child_burst_last_cached);
ANDROID_KABI_USE(4, u32 slice_load);
```

槽位布局与未启用 BORE 时逐字节一致，因此 vendor_dlkm 不需要跟着换。
**注意**：任何直接按偏移量读 `sched_entity` 字段的厂商模块都会错位，不再兼容。

## 可调参数（默认值）

| sysctl | 默认 | 含义 |
|---|---|---|
| `sched_bore` | 1 | 总开关。`echo 0` 关闭、`echo 1` 开启，重启恢复 |
| `sched_burst_penalty_offset` | 22 | 零点，约 4.19 ms。调大 = 更保守 |
| `sched_burst_penalty_scale` | 1280 | 罚分增益（/1024）。一般别动 |
| `sched_burst_fork_atavistic` | 2 | fork 继承：0 关，1 父进程，2 拓扑 hub/stub |
| `sched_burst_cache_lifetime` | 60000000 | 子进程 burst 缓存有效期（ns） |
| `sched_burst_score_rounding` | 0 | 罚分加 2 做四舍五入 |
| `sched_burst_smoothness_long` | 1 | 罚分上升时的平滑移位 |
| `sched_burst_smoothness_short` | 0 | 罚分下降时的平滑移位 |

## 基础时间片（4.1.1 行为变化，容易被忽略）

4.1.1 把 `sysctl_sched_base_slice` 从 EEVDF 的 700 µs 改成 `1s / HZ`，
并把 `sysctl_sched_tunable_scaling` 强制为 `NONE`。HZ=250 时即 **4 ms**，
不再随核数放大；另设 `sysctl_sched_min_base_slice = 2 ms`。

从旧版换过来觉得"没以前跟手"，多半是这个原因，不是罚分变弱。

## 真机验证（刷完必做）

1. 确认版本串：

   ```
   uname -r
   # 期望：6.6.165-android15-8-bore411-adios4-4k
   ```

2. 确认是 4.1.1（唯一判据，旧版只有一个 `sched_bore`）：

   ```
   ls /proc/sys/kernel | grep sched_burst
   # 期望 7 行：cache_lifetime / fork_atavistic / penalty_offset /
   #           penalty_scale / score_rounding / smoothness_long / smoothness_short
   ```

3. `cat /proc/sys/kernel/sched_bore` 读到 `1` 即为开启（`proc_dobool` 按 `%lu` 打印，
   显示 0/1，不是 Y/N）。

4. debugfs 默认未挂载，`base_slice_ns` 看不到不代表没生效：

   ```
   mount -t debugfs none /sys/kernel/debug
   cat /sys/kernel/debug/sched/base_slice_ns     # 期望 4000000
   cat /sys/kernel/debug/sched/min_base_slice_ns # 期望 2000000
   ```

   本构建 `CONFIG_SCHED_DEBUG=y`，挂上 debugfs 后 `/proc/sched_debug` 会多一列
   `slice_score`，可以直接观察罚分实时变化。

## 调参建议

- 体感变钝：先 `echo 0 > /proc/sys/kernel/sched_bore` 做对照，别急着怀疑别的改动
- 想更激进：调小 `sched_burst_penalty_offset`（下限注意别低于 ~18，否则零点太靠前）
- 想更保守：调大 `sched_burst_penalty_offset`
- 时间片太长：`echo 1000000 > /sys/kernel/debug/sched/min_base_slice_ns`
- `scale` 只在确认 `offset` 调不动之后才碰

## 已知问题

- 长期稳定性仍在观察，`sched_bore=1` 目前只在 Turbo 4 Pro 上短时间验证过
- debugfs 重启后失效，需要重新挂载
- 与 uclamp / task_profiles / cpuset 的叠加行为未系统测试
