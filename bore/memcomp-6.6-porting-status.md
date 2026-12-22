# Onyx 6.6.165-BuryKernel-3100 Memcomp 实验移植

基于 Onyx public #9 ae20ab5 和 ACK 212c9ae8e217ddecb897bcd3d994c564b3103e97。仅 memcomp-lab-6.6 工作流设置 MEMCOMP_LAB=1。保留 ZRAM、Onyx public、HMBIRD 修复、KMI 比对和 AutoFDO。禁用 ZSWAP。

来源为 [cnxysoft/kernel_xiaomi_dada_gki 的 0001–0016](https://github.com/cnxysoft/kernel_xiaomi_dada_gki/tree/ca0580ef81164f987da3aa24ecd07bf0c8fef04f/patches/memcomp)，配置参考同一提交 config/vendor-memcomp-zram.config。保留代码中的 SPDX 和作者声明。整合补丁内含核心代码、头文件、KUnit 源码和所有接线，替换此前未通过构建的 6.1 实验移植，构建无需在线拉取 Memcomp。

## 6.6.165 适配

- 保留 Android reclaim hooks 和 THP 的 memcg 切换。只在 shrink_folio_list 内清理 reservation、延迟批次和引用。保留 rmap 对 hugetlb 的独立处理。
- shmem_free_swap 区分压缩项、普通交换项和 swapin-error 标记。换入沿用原 inode 块计费，由 shmem_add_to_page_cache 为非 swapcache 页执行一次 memcg 计费。保持换入换出 vendor 统计配对。
- 补丁在 ACK 更新、KMI 兼容补丁及 #9 公版补丁之后用 git apply 严格应用。先编译主要改动对象，再链接 Image，校验配置、内嵌配置、镜像、AutoFDO 和原有 Onyx KMI 基线。

## 验证边界

本地已对所涉 ACK 文件核对 blob，叠加相关公版修改后完成正向应用和结果树比对。CI 结果以对应提交的 Actions 为准。正式镜像不运行 KUnit。仍需单独验证格式与零页 KUnit、真机冷启动及 zram0、匿名页回读和 fork COW、tmpfs 写读与截断、内存压力下的迁移及待机唤醒。对比原始数据校验和，检查 dmesg、pstore、memcg 和池占用回落。未验证前仅供实验。
