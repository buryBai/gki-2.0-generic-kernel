#!/usr/bin/env bash
# =============================================================================
# integrate-sukisu.sh -- 把 SukiSU-Nova（可选 SUSFS）集成进内核源码树（幂等）
#
# 普通模式（kprobe，无 SUSFS）：
#   KERNEL_DIR=/path/to/common KSU_REF=v3.0.0 bash scripts/integrate-sukisu.sh
#
# SUSFS 模式（builtin-new + susfs4ksu 内联 hook）：
#   KERNEL_DIR=/path/to/common SUSFS=1 bash scripts/integrate-sukisu.sh
#
# 环境变量：
#   KERNEL_DIR    内核源码树根（含 drivers/ arch/ fs/）
#   KSU_REPO      SukiSU 仓库
#   KSU_REF       默认 v3.0.0；SUSFS=1 时默认 builtin-new 的固定 commit
#   KSU_SRC       已克隆好的 SukiSU 源码（可选）
#   SUSFS         1 = 集成 SUSFS
#   SUSFS_REPO    susfs4ksu 仓库（默认 GitLab）
#   SUSFS_REF     susfs4ksu commit（固定）
#   KPM           1 = 打开 CONFIG_KPM
# =============================================================================
set -euo pipefail

SUSFS="${SUSFS:-0}"
case "$SUSFS" in 1|true|TRUE|yes) SUSFS=1 ;; *) SUSFS=0 ;; esac
FEATURES="${FEATURES:-0}"
case "$FEATURES" in
    3) FEATURES=3 ;;
    2) FEATURES=2 ;;
    1|true|TRUE|yes) FEATURES=1 ;;
    *) FEATURES=0 ;;
esac

KSU_REPO="${KSU_REPO:-https://github.com/SukiSU-Nova/SukiSU-Nova}"
if [ "$SUSFS" = 1 ]; then
    # builtin-new 分支：SUSFS 内联 hook + Kconfig 里的 SUSFS 选项
    KSU_REF="${KSU_REF:-5a3ec4145059ed2c4f22c70a16a28a616e104c33}"
else
    KSU_REF="${KSU_REF:-v3.0.0}"
fi

SUSFS_REPO="${SUSFS_REPO:-https://gitlab.com/simonpunk/susfs4ksu}"
SUSFS_REF="${SUSFS_REF:-27dd26e169d1ccec7b4d48bb2d157aaa90bb18a5}"
SUSFS_PATCH_NAME="50_add_susfs_in_gki-android15-6.6.patch"

KPM="${KPM:-0}"
REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
KERNEL_DIR="${KERNEL_DIR:-$(pwd)}"
KSU_SRC="${KSU_SRC:-}"

log() { printf '[sukisu] %s\n' "$*"; }
die() { printf '[sukisu][ERROR] %s\n' "$*" >&2; exit 1; }

case "$KPM" in 1|true|TRUE|yes) KPM=1 ;; *) KPM=0 ;; esac

[ -d "$KERNEL_DIR/drivers" ] || die "$KERNEL_DIR 不是内核源码树（缺 drivers/）"
[ -f "$KERNEL_DIR/Makefile" ] || die "$KERNEL_DIR 不是内核源码树（缺 Makefile）"

KSU_DIR="$KERNEL_DIR/KernelSU"

fetch_ksu() {
    if [ -n "$KSU_SRC" ]; then
        [ -f "$KSU_SRC/kernel/Kconfig" ] || die "KSU_SRC=$KSU_SRC 不是 SukiSU 源码（缺 kernel/Kconfig）"
        rm -rf "$KSU_DIR"
        mkdir -p "$KSU_DIR"
        cp -a "$KSU_SRC/." "$KSU_DIR/"
        log "使用本地 SukiSU 源码：$KSU_SRC"
        return 0
    fi

    if [ -d "$KSU_DIR/.git" ]; then
        log "复用已有 SukiSU 仓库，切换到 $KSU_REF"
        git -C "$KSU_DIR" fetch --depth 1 origin "$KSU_REF"
        git -C "$KSU_DIR" checkout -q --detach FETCH_HEAD
    else
        rm -rf "$KSU_DIR"
        log "克隆 $KSU_REPO ($KSU_REF)"
        if ! git clone --depth 1 --branch "$KSU_REF" "$KSU_REPO" "$KSU_DIR" 2>/dev/null; then
            log "按 ref 浅克隆失败，改为 init + fetch 指定 commit"
            rm -rf "$KSU_DIR"
            mkdir -p "$KSU_DIR"
            git -C "$KSU_DIR" init -q
            git -C "$KSU_DIR" remote add origin "$KSU_REPO"
            git -C "$KSU_DIR" fetch --depth 1 origin "$KSU_REF"
            git -C "$KSU_DIR" checkout -q --detach FETCH_HEAD
        fi
    fi
    [ -f "$KSU_DIR/kernel/Kconfig" ] || die "SukiSU 源码不完整：缺 $KSU_DIR/kernel/Kconfig"
}

link_ksu() {
    local rel
    rel="$(realpath --relative-to="$KERNEL_DIR/drivers" "$KSU_DIR/kernel")"
    rm -rf "$KERNEL_DIR/drivers/kernelsu"
    ln -s "$rel" "$KERNEL_DIR/drivers/kernelsu"
    log "drivers/kernelsu -> $rel"

    if ! grep -q 'kernelsu/' "$KERNEL_DIR/drivers/Makefile"; then
        printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$KERNEL_DIR/drivers/Makefile"
        log "drivers/Makefile 已追加 obj-\$(CONFIG_KSU) += kernelsu/"
    fi

    if ! grep -q 'drivers/kernelsu/Kconfig' "$KERNEL_DIR/drivers/Kconfig"; then
        sed -i '0,/^endmenu/s#^endmenu#source "drivers/kernelsu/Kconfig"\nendmenu#' \
            "$KERNEL_DIR/drivers/Kconfig"
        log "drivers/Kconfig 已插入 source \"drivers/kernelsu/Kconfig\""
    fi

    grep -q 'drivers/kernelsu/Kconfig' "$KERNEL_DIR/drivers/Kconfig" \
        || die "drivers/Kconfig 注入失败（没有找到 endmenu？）"
}

install_susfs() {
    local tmp patch_file arch root
    tmp="$(mktemp -d)"
    patch_file="$tmp/susfs.patch"

    if [ -f "$REPO_ROOT/bore/susfs/$SUSFS_PATCH_NAME" ]; then
        log "使用包内 SUSFS 文件（$SUSFS_REF）"
        cp "$REPO_ROOT/bore/susfs/$SUSFS_PATCH_NAME" "$patch_file"
        cp "$REPO_ROOT/bore/susfs/susfs.c" "$KERNEL_DIR/fs/susfs.c"
        cp "$REPO_ROOT/bore/susfs/susfs.h" "$KERNEL_DIR/include/linux/susfs.h"
        cp "$REPO_ROOT/bore/susfs/susfs_def.h" "$KERNEL_DIR/include/linux/susfs_def.h"
    else
        log "下载 susfs4ksu 归档（$SUSFS_REF）"
        arch="$tmp/susfs.tar.gz"
        if ! curl -fsSL --retry 5 --retry-all-errors --retry-delay 20 \
                --max-time 300 \
                "$SUSFS_REPO/-/archive/$SUSFS_REF/susfs4ksu-$SUSFS_REF.tar.gz" \
                -o "$arch"; then
            rm -rf "$tmp"
            die "下载 SUSFS 归档失败（GitLab 可能限流），请稍后重试"
        fi
        tar -xzf "$arch" -C "$tmp" || { rm -rf "$tmp"; die "解压 SUSFS 归档失败"; }
        root="$tmp/susfs4ksu-$SUSFS_REF"
        cp "$root/kernel_patches/$SUSFS_PATCH_NAME" "$patch_file"
        cp "$root/kernel_patches/fs/susfs.c" "$KERNEL_DIR/fs/susfs.c"
        cp "$root/kernel_patches/include/linux/susfs.h" "$KERNEL_DIR/include/linux/susfs.h"
        cp "$root/kernel_patches/include/linux/susfs_def.h" "$KERNEL_DIR/include/linux/susfs_def.h"
    fi

    if ! grep -q 'susfs.o' "$KERNEL_DIR/fs/Makefile"; then
        printf '\nobj-$(CONFIG_KSU_SUSFS) += susfs.o\n' >> "$KERNEL_DIR/fs/Makefile"
    fi

    rm -f "$KERNEL_DIR/android/abi_gki_protected_exports_aarch64" \
          "$KERNEL_DIR/android/abi_gki_protected_exports_x86_64" 2>/dev/null || true

    log "应用 SUSFS 内核补丁（patch -p1 --fuzz=3）"
    if ! ( cd "$KERNEL_DIR" && patch -p1 --forward --fuzz=3 < "$patch_file" ); then
        rm -rf "$tmp"
        die "SUSFS 补丁应用失败。把上面的 failed hunk 行发我"
    fi
    rm -rf "$tmp"
    log "SUSFS 内核补丁应用完成"
}

enable_config() {
    local defconfig="$KERNEL_DIR/arch/arm64/configs/gki_defconfig"

    [ -f "$defconfig" ] || die "找不到 $defconfig"
    if ! grep -q '^# --- SukiSU-Nova' "$defconfig"; then
        {
            echo ''
            echo '# --- SukiSU-Nova ---'
            echo 'CONFIG_KSU=y'
        } >> "$defconfig"
        log "gki_defconfig 已追加 CONFIG_KSU=y"
    fi

    if [ "$SUSFS" = 1 ]; then
        grep -q '^CONFIG_KSU_SUSFS=y' "$defconfig" || echo 'CONFIG_KSU_SUSFS=y' >> "$defconfig"
        log "gki_defconfig 已追加 CONFIG_KSU_SUSFS=y"
    fi

    if [ "$KPM" = 1 ]; then
        grep -q '^CONFIG_KPM=y' "$defconfig" || echo 'CONFIG_KPM=y' >> "$defconfig"
        log "gki_defconfig 已追加 CONFIG_KPM=y"
    else
        sed -i '/^CONFIG_KPM=y$/d' "$defconfig"
    fi
}

fetch_ksu
link_ksu
if [ "$SUSFS" = 1 ]; then
    install_susfs
fi
if [ "$FEATURES" -ge 1 ]; then
    log "应用功能增强（lz4kd / BBR3 / ADIOS / BORE）"
    FEATURES="$FEATURES" bash "$(dirname "${BASH_SOURCE[0]}")/features.sh" "$KERNEL_DIR"
fi
enable_config

log "完成：$(git -C "$KSU_DIR" describe --tags --always 2>/dev/null || echo "$KSU_REF")"
log "SUSFS=$SUSFS  FEATURES=$FEATURES  KPM=$KPM"
log "下一步：make O=out ARCH=arm64 LLVM=1 gki_defconfig && make ... Image"
