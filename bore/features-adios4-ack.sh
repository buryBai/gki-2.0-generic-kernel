#!/usr/bin/env bash
# =============================================================================
# features.sh -- 在内核树上追加功能增强（配合 SUSFS 版使用）
#   1) lz4k / lz4kd ZRAM 压缩算法（SukiSU_patch）
#   2) BBR3 TCP 拥塞控制（WildKernels kernel_patches）
#
# 用法：bash scripts/features.sh <内核树目录>
# 由 integrate-sukisu.sh 在 FEATURES=1 时调用。
# =============================================================================
set -euo pipefail

KERNEL_DIR="${1:?用法: features.sh <kernel_dir>}"
FEATURES="${FEATURES:-1}"
LZ4K_RAW="${LZ4K_RAW:-https://raw.githubusercontent.com/SukiSU-Nova/SukiSU_patch/main/other/zram}"
BBR3_PATCH_URL="${BBR3_PATCH_URL:-https://raw.githubusercontent.com/WildKernels/kernel_patches/main/common/bbrv3/0001-net-tcp-backport-BBRv3-to-android15-6.6.patch}"
ADIOS_PATCH_URL="${ADIOS_PATCH_URL:-https://github.com/brokestar233/android_kernel_common_oneplus_sm8750/commit/21a2f5acd267b59caf06620a38df69aef9b6483e.patch}"
ADIOS4_PATCH="${ADIOS4_PATCH:-$(dirname "${BASH_SOURCE[0]}")/adios4-6.6.patch}"

log() { printf '[features] %s\n' "$*"; }
die() { printf '[features][ERROR] %s\n' "$*" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

apply_patch() {
    local p="$1" name="$2"
    log "应用 $name 补丁"
    if ! ( cd "$KERNEL_DIR" && patch -p1 --forward --fuzz=3 < "$p" ); then
        die "$name 补丁应用失败，把上面的 FAILED hunk 发我"
    fi
}

# ---------------------------------------------------------------------------
# 1. lz4k / lz4kd ZRAM 压缩
# ---------------------------------------------------------------------------
if [ "${FEATURE_LZ4KD:-1}" = 1 ]; then
    log "添加 lz4k / lz4kd 压缩算法"
    mkdir -p "$KERNEL_DIR/crypto" "$KERNEL_DIR/include/linux" \
             "$KERNEL_DIR/lib/lz4k" "$KERNEL_DIR/lib/lz4kd"

    curl -fsSL "$LZ4K_RAW/lz4k/crypto/lz4k.c"   -o "$KERNEL_DIR/crypto/lz4k.c"   || die "下载 crypto/lz4k.c 失败"
    curl -fsSL "$LZ4K_RAW/lz4k/crypto/lz4kd.c"  -o "$KERNEL_DIR/crypto/lz4kd.c"  || die "下载 crypto/lz4kd.c 失败"
    curl -fsSL "$LZ4K_RAW/lz4k/include/linux/lz4k.h"  -o "$KERNEL_DIR/include/linux/lz4k.h"  || die "下载 lz4k.h 失败"
    curl -fsSL "$LZ4K_RAW/lz4k/include/linux/lz4kd.h" -o "$KERNEL_DIR/include/linux/lz4kd.h" || die "下载 lz4kd.h 失败"

    for f in Makefile lz4k_decode.c lz4k_encode.c lz4k_encode_private.h lz4k_private.h; do
        curl -fsSL "$LZ4K_RAW/lz4k/lib/lz4k/$f" -o "$KERNEL_DIR/lib/lz4k/$f" || die "下载 lib/lz4k/$f 失败"
    done
    for f in Makefile lz4kd_decode.c lz4kd_decode_delta.c lz4kd_encode.c lz4kd_encode_delta.c lz4kd_encode_private.h lz4kd_private.h; do
        curl -fsSL "$LZ4K_RAW/lz4k/lib/lz4kd/$f" -o "$KERNEL_DIR/lib/lz4kd/$f" || die "下载 lib/lz4kd/$f 失败"
    done

    curl -fsSL "$LZ4K_RAW/zram_patch/6.6/lz4kd.patch" -o "$TMP/lz4kd.patch" || die "下载 lz4kd.patch 失败"
    apply_patch "$TMP/lz4kd.patch" "lz4kd"
    blacklist_fix="$(realpath -- "$(dirname "${BASH_SOURCE[0]}")/../bore/lz4kd-module-blacklist-error.patch")"
    git -C "$KERNEL_DIR" apply --check --whitespace=error "$blacklist_fix"
    git -C "$KERNEL_DIR" apply --whitespace=error "$blacklist_fix"
fi

# ---------------------------------------------------------------------------
# 2. BBR3
# ---------------------------------------------------------------------------
if [ "${FEATURE_BBR3:-1}" = 1 ]; then
    log "添加 BBR3"
    curl -fsSL "$BBR3_PATCH_URL" -o "$TMP/bbr3.patch" || die "下载 BBR3 补丁失败"
    apply_patch "$TMP/bbr3.patch" "BBR3"
fi

# ---------------------------------------------------------------------------
# 3. ADIOS / 4. BORE（FEATURES=2）
# ---------------------------------------------------------------------------
if [ "${FEATURES}" -ge 2 ] 2>/dev/null; then
    if [ "${FEATURE_ADIOS4:-0}" = 1 ]; then
        # ADIOS4（firelzrd/adios v4.0.0-rc1）6.6 移植版：与 OnePlus ADIOS3
        # 共用 CONFIG_MQ_IOSCHED_ADIOS 但源码不同，二者只能选其一
        log "应用 ADIOS4 6.6 移植补丁（替代 OnePlus ADIOS3）"
        ADIOS4_PATCH="$(realpath -- "$ADIOS4_PATCH")"
        git -C "$KERNEL_DIR" apply --check "$ADIOS4_PATCH"
        git -C "$KERNEL_DIR" apply "$ADIOS4_PATCH"
elif [ "${FEATURE_ADIOS:-1}" = 1 ]; then
	log "添加 ADIOS 调度器"
	curl -fsSL "$ADIOS_PATCH_URL" -o "$TMP/adios.patch" || die "下载 ADIOS 补丁失败"
	# ADIOS 提交里对 kernel/module/main.c 的改动会和 lz4kd 补丁冲突，这里剔除该文件
	awk '/^diff --git /{skip=($0 ~ /kernel\/module\/main\.c/)} !skip' \
	    "$TMP/adios.patch" > "$TMP/adios-filtered.patch"
	apply_patch "$TMP/adios-filtered.patch" "ADIOS"
fi

fi

log "功能增强完成"
