#!/usr/bin/env bash
# =============================================================================
# pack-ak3.sh -- 把编译好的 Image 打进 AnyKernel3 zip
#
# 用法：
#   bash scripts/pack-ak3.sh <Image> [输出目录]
#   KERNEL_RELEASE=6.6.158-android15-8-ksu-4k KSU_REF=v3.0.0 \
#       bash scripts/pack-ak3.sh out/arch/arm64/boot/Image dist
#
# 环境变量：
#   AK3_REPO    AnyKernel3 模板仓库（默认 osm0sis/AnyKernel3）
#   AK3_SRC     已有本地 AnyKernel3 目录（给了就不 clone）
#   AK3_CACHE   模板缓存目录（默认 ~/.cache/anykernel3/AnyKernel3）
#   KERNEL_RELEASE  uname -r 字符串（用于命名，缺省从 Image 提取）
#   KSU_REF     SukiSU-Nova 版本（仅用于命名）
#   KSU_KPM     1 表示带 KPM（仅用于命名）
# =============================================================================
set -Eeuo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

IMAGE="${1:?用法: pack-ak3.sh <Image> [dist目录]}"
DIST_DIR="${2:-$REPO_ROOT/dist}"

AK3_REPO="${AK3_REPO:-https://github.com/osm0sis/AnyKernel3}"
AK3_SRC="${AK3_SRC:-}"
AK3_CACHE="${AK3_CACHE:-$HOME/.cache/anykernel3/AnyKernel3}"

KSU_REF="${KSU_REF:-v3.0.0}"
KSU_KPM="${KSU_KPM:-0}"
KSU_SUSFS="${KSU_SUSFS:-0}"

log()  { printf '[ak3] %s\n' "$*"; }
warn() { printf '[ak3][warn] %s\n' "$*" >&2; }
die()  { printf '[ak3][ERROR] %s\n' "$*" >&2; exit 1; }

[ -f "$IMAGE" ] || die "Image 不存在：$IMAGE"
[ "$(wc -c < "$IMAGE")" -gt 1048576 ] || die "Image 太小（<1MB），是不是传错文件了：$IMAGE"
command -v zip    >/dev/null 2>&1 || die "缺少 zip 命令：apt install zip"
command -v unzip  >/dev/null 2>&1 || die "缺少 unzip 命令：apt install unzip"

detect_release() {
    local v
    v="$(strings -a "$IMAGE" 2>/dev/null | grep -m1 'Linux version' | awk '{print $3}' || true)"
    printf '%s' "${v:-unknown}"
}

KERNEL_RELEASE="${KERNEL_RELEASE:-$(detect_release)}"

# ---------------------------------------------------------------------------
# 准备 AnyKernel3 模板
#   优先用仓库内自带的 ak3/template（取自已验证可在 Turbo 4 Pro 刷入的
#   Wild Kernels AK3 安装器：AnyKernel3 core + magiskboot/busybox 等工具），
#   这样无需联网、刷入行为与已验证包一致。
# ---------------------------------------------------------------------------
VENDOR_TPL="$REPO_ROOT/ak3/template"
if [ -f "$VENDOR_TPL/tools/ak3-core.sh" ]; then
    TEMPLATE="$VENDOR_TPL"
    log "使用内置安装器模板：$VENDOR_TPL"
elif [ -n "$AK3_SRC" ]; then
    [ -f "$AK3_SRC/tools/ak3-core.sh" ] || die "AK3_SRC=$AK3_SRC 不是 AnyKernel3 模板（缺 tools/ak3-core.sh）"
    TEMPLATE="$AK3_SRC"
else
    if [ ! -f "$AK3_CACHE/tools/ak3-core.sh" ]; then
        log "克隆 AnyKernel3 模板：$AK3_REPO"
        rm -rf "$AK3_CACHE"
        git clone --depth 1 "$AK3_REPO" "$AK3_CACHE" || die "克隆 AnyKernel3 失败（网络？）"
    fi
    TEMPLATE="$AK3_CACHE"
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

[ -f "$REPO_ROOT/ak3/anykernel.sh" ] || die "缺 $REPO_ROOT/ak3/anykernel.sh（把本工具包的 ak3/ 一起复制到仓库根目录）"

cp -a "$TEMPLATE/." "$WORK/"
rm -rf "$WORK/.git" "$WORK/.github" "$WORK/.gitignore" "$WORK/README.md" \
       "$WORK/patch" "$WORK/ramdisk" "$WORK/Image" "$WORK/Image.gz" \
       "$WORK/Image.lz4" "$WORK/zImage" "$WORK/kernel"

install -m 644 "$IMAGE" "$WORK/Image"
install -m 755 "$REPO_ROOT/ak3/anykernel.sh" "$WORK/anykernel.sh"
if [ -f "$REPO_ROOT/ak3/banner" ]; then
    install -m 644 "$REPO_ROOT/ak3/banner" "$WORK/banner"
fi

[ -f "$WORK/tools/magiskboot" ] || die "模板缺 tools/magiskboot，检查 AnyKernel3 仓库"
[ -f "$WORK/META-INF/com/google/android/update-binary" ] || die "模板缺 META-INF/update-binary"

# 从 Windows/zip 解出来的文件没有可执行位，这里强制修正（zip 会记录 755）
chmod 755 "$WORK/META-INF/com/google/android/update-binary"
for t in "$WORK"/tools/*; do
    if [ -f "$t" ]; then
        chmod 755 "$t"
    fi
done
chmod 644 "$WORK/META-INF/com/google/android/updater-script" 2>/dev/null || true
if [ -f "$WORK/LICENSE" ]; then
    chmod 644 "$WORK/LICENSE"
fi

# ---------------------------------------------------------------------------
# 打包
# ---------------------------------------------------------------------------
mkdir -p "$DIST_DIR"
SAFE_REF="$(printf '%s' "$KSU_REF" | tr '/: ' '___')"
KPM_TAG=""
if [ "$KSU_KPM" = 1 ]; then
    KPM_TAG="_KPM"
fi
SUSFS_TAG=""
if [ "$KSU_SUSFS" = 1 ]; then
    SUSFS_TAG="_SUSFS"
fi
NAME="AK3_GKI_${KERNEL_RELEASE}_SukiSU-Nova_${SAFE_REF}${KPM_TAG}${SUSFS_TAG}_$(date +%Y%m%d-%H%M).zip"
OUT="$(cd "$DIST_DIR" && pwd)/$NAME"

log "写入：$OUT"
( cd "$WORK" && zip -q -r9 "$OUT" . )
chmod 644 "$OUT"

# 自检
for f in anykernel.sh Image tools/ak3-core.sh tools/magiskboot \
         META-INF/com/google/android/update-binary \
         META-INF/com/google/android/updater-script; do
    unzip -l "$OUT" | awk '{print $4}' | grep -qx "$f" || die "zip 自检失败：缺 $f"
done

# update-binary 必须可执行
if ! unzip -Z "$OUT" 'META-INF/com/google/android/update-binary' 2>/dev/null | grep -q '^-rwx'; then
    warn "update-binary 在 zip 中可能不是 755，刷入器可能拒绝执行（用 Linux 打包可避免）"
fi

( cd "$DIST_DIR" && sha256sum "$NAME" > "$NAME.sha256" )

log "完成：$OUT（$(du -h "$OUT" | cut -f1)）"
log "sha256：$(cut -d' ' -f1 "$OUT.sha256")"
log "内核：$KERNEL_RELEASE  SukiSU-Nova：$KSU_REF  KPM：$KSU_KPM"
