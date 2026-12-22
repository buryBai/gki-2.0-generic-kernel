#!/usr/bin/env bash
# =============================================================================
# build-sukisu-ak3.sh
#   GKI 2.0 6.6.163 (android15-6.6 / KMI 8 / 4K) + SukiSU-Nova 内置
#   -> Image -> AnyKernel3 刷机包（zip）
#
# 一键流程：
#   1) 按 SHA 拉取 AOSP ACK android15-6.6 指定 commit（浅取，不要历史）
#   2) 依次 git am 本仓库 patches/*.patch（84 个）
#   3) 集成 SukiSU-Nova 内核代码（scripts/integrate-sukisu.sh）
#   4) clang-19/lld-19 编译 Image（ThinLTO + AutoFDO 默认开启）
#   5) 校验 .config / vmlinux / Image 里确实有 KSU
#   6) 用 scripts/pack-ak3.sh 打出 dist/*.zip
#
# 只打包已有 Image（不编译）：
#   bash scripts/build-sukisu-ak3.sh --image out/arch/arm64/boot/Image
#
# 常用参数：
#   -j N                并行数（默认 nproc；内存 <16G 建议 2~4）
#   --no-afdo           关闭 AutoFDO（更快、省内存；性能略降）
#   --kpm               打开 CONFIG_KPM（SukiSU KPM）
#   --localversion S    覆盖 uname -r（默认 -BuryKernel-3100-4k）
#   --clean             删除并重建源码树/输出目录
#   --dist DIR          输出目录（默认 ./dist）
# =============================================================================
set -Eeuo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

ACK_REPO="${ACK_REPO:-https://android.googlesource.com/kernel/common}"
ACK_BRANCH="${ACK_BRANCH:-android15-6.6}"
ACK_COMMIT="${ACK_COMMIT:-448c303366032107c46d39006c8127a5ca967a26}"

GKI_ROOT="${GKI_ROOT:-$HOME/gki-kernel}"
KERNEL_SRC="${KERNEL_SRC:-$GKI_ROOT/common}"
OUT_DIR="${OUT_DIR:-$GKI_ROOT/out}"
PATCH_DIR="${PATCH_DIR:-$REPO_ROOT/patches}"
DIST_DIR="${DIST_DIR:-$REPO_ROOT/dist}"

KSU_REF="${KSU_REF:-v3.0.0}"
KPM="${KPM:-0}"
SUSFS="${SUSFS:-0}"
FEATURES="${FEATURES:-0}"
FEATURE_ADIOS4="${FEATURE_ADIOS4:-0}"
FEATURE_HMBIRD="${FEATURE_HMBIRD:-0}"
FEATURE_ONYX_PUBLIC="${FEATURE_ONYX_PUBLIC:-0}"
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"
LOCALVERSION="${LOCALVERSION:--BuryKernel-3100-4k}"
USE_AFDO="${USE_AFDO:-1}"

CLEAN=0
IMAGE_ONLY=""
IMAGE_PATH=""
KERNEL_RELEASE=""

MAKE_COMMON=()
HOSTCFLAGS_EXTRA=()

log()  { printf '\n\033[1;32m==>\033[0m %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    sed -n '2,28p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
}

while [ $# -gt 0 ]; do
    case "$1" in
        --image)          IMAGE_ONLY="${2:?--image 需要路径}"; shift 2 ;;
        --image=*)        IMAGE_ONLY="${1#*=}"; shift ;;
        --no-afdo)        USE_AFDO=0; shift ;;
        --afdo)           USE_AFDO=1; shift ;;
        --kpm)            KPM=1; shift ;;
        --susfs)          SUSFS=1; shift ;;
        --features)       FEATURES=1; shift ;;
        -j|--jobs)        JOBS="${2:?}"; shift 2 ;;
        -j*)              JOBS="${1#-j}"; shift ;;
        --localversion)   LOCALVERSION="${2:?}"; shift 2 ;;
        --localversion=*) LOCALVERSION="${1#*=}"; shift ;;
        --dist)           DIST_DIR="${2:?}"; shift 2 ;;
        --clean)          CLEAN=1; shift ;;
        -h|--help)        usage ;;
        *)                die "未知参数：$1（试 --help）" ;;
    esac
done

case "$KPM" in 1|true|TRUE|yes|y) KPM=1 ;; *) KPM=0 ;; esac
case "$SUSFS" in 1|true|TRUE|yes|y) SUSFS=1 ;; *) SUSFS=0 ;; esac
case "$FEATURES" in
    3) FEATURES=3 ;;
    2) FEATURES=2 ;;
    1|true|TRUE|yes|y) FEATURES=1 ;;
    *) FEATURES=0 ;;
esac
case "$FEATURE_ADIOS4" in
    1|true|TRUE|yes|y) FEATURE_ADIOS4=1 ;;
    *) FEATURE_ADIOS4=0 ;;
esac
case "$USE_AFDO" in 1|true|TRUE|yes|y) USE_AFDO=1 ;; *) USE_AFDO=0 ;; esac
case "$FEATURE_HMBIRD" in
    0) ;;
    1)
        [ -z "$IMAGE_ONLY" ] || die "风驰构建需要从源码编译，不能使用 --image"
        [ "${FEATURE_BORE:-0}:${BORE_DEFAULT:-0}:$FEATURE_ADIOS4:$FEATURES" = 1:1:1:3 ] \
            || die "此风驰补丁基于默认启用 BORE 4.1.1 的 ADIOS4 构建"
        ;;
    *) die "FEATURE_HMBIRD 必须为 0 或 1" ;;
esac
case "$FEATURE_ONYX_PUBLIC" in
    0) ;;
    1) [ "$FEATURE_HMBIRD" = 1 ] || die "Onyx 公开配置要求 FEATURE_HMBIRD=1" ;;
    *) die "FEATURE_ONYX_PUBLIC 必须为 0 或 1" ;;
esac

detect_release() {
    local f="$1" v=""
    v="$(strings -a "$f" 2>/dev/null | grep -m1 'Linux version' | awk '{print $3}' || true)"
    printf '%s' "${v:-unknown}"
}

# ---------------------------------------------------------------------------
# 工具链
# ---------------------------------------------------------------------------
setup_toolchain() {
    local d
    for d in "${CLANG_PREFIX:-}" /usr/lib/llvm-19/bin /usr/lib/llvm-18/bin /usr/local/opt/llvm/bin; do
        if [ -n "$d" ] && [ -x "$d/clang" ]; then
            export PATH="$d:$PATH"
            break
        fi
    done
    command -v clang >/dev/null 2>&1 \
        || die "找不到 clang。请安装 clang-19/lld-19（apt install clang-19 lld-19），或用 CLANG_PREFIX=... 指定"
    info "clang: $(command -v clang) -> $(clang --version | head -n1)"

    export ARCH=arm64
    export LLVM=1

    # 仓库脚本用到的本地宿主工具（存在才用，避免污染 PATH）
    if [ -d "$GKI_ROOT/kbt/linux-x86/bin" ]; then
        export PATH="$GKI_ROOT/kbt/linux-x86/bin:$PATH"
    fi
    if [ -d "$GKI_ROOT/tools/lld19/usr/bin" ]; then
        export PATH="$GKI_ROOT/tools/lld19/usr/bin:$PATH"
    fi
    if [ -d "$GKI_ROOT/kbt/linux-x86/lib64" ]; then
        export LD_LIBRARY_PATH="$GKI_ROOT/kbt/linux-x86/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    fi
    if [ -x "$GKI_ROOT/hosttools/root/usr/bin/bison" ]; then
        export PATH="$GKI_ROOT/hosttools/root/usr/bin:$PATH"
        export BISON_PKGDATADIR="$GKI_ROOT/hosttools/root/usr/share/bison"
        if [ -x "$GKI_ROOT/hosttools/root/usr/bin/m4" ]; then
            export M4="$GKI_ROOT/hosttools/root/usr/bin/m4"
        fi
    fi

    command -v zip >/dev/null 2>&1 || warn "没有 zip 命令，打包会失败：apt install zip"
}

# ---------------------------------------------------------------------------
# 1. 源码树 + 补丁
# ---------------------------------------------------------------------------
fetch_ack() {
    local marker="$KERNEL_SRC/.gki-base-commit"

    if [ -d "$KERNEL_SRC" ] && [ -f "$marker" ] && [ "$(cat "$marker")" = "$ACK_COMMIT" ]; then
        info "复用内核树：$KERNEL_SRC"
        return 0
    fi

    if [ -d "$KERNEL_SRC" ] && [ -n "$(ls -A "$KERNEL_SRC" 2>/dev/null || true)" ]; then
        if [ "$CLEAN" != 1 ]; then
            die "目录 $KERNEL_SRC 已存在但不是本脚本创建的（缺 .gki-base-commit）。加 --clean 重建，或换 KERNEL_SRC=..."
        fi
        rm -rf "$KERNEL_SRC"
    fi

    mkdir -p "$GKI_ROOT"
    mkdir -p "$KERNEL_SRC"
    git -C "$KERNEL_SRC" init -q
    git -C "$KERNEL_SRC" remote add origin "$ACK_REPO" 2>/dev/null \
        || git -C "$KERNEL_SRC" remote set-url origin "$ACK_REPO"

    info "git fetch --depth 1 $ACK_COMMIT"
    if git -C "$KERNEL_SRC" fetch --depth 1 origin "$ACK_COMMIT" 2>/dev/null; then
        git -C "$KERNEL_SRC" checkout -q --detach FETCH_HEAD
        ACK_COMMIT="$(git -C "$KERNEL_SRC" rev-parse HEAD)"
    else
        warn "按 SHA 浅取失败，回退 gitiles 归档（无 git 历史，仅用于打补丁）"
        rm -rf "$KERNEL_SRC"
        mkdir -p "$KERNEL_SRC"
        curl -fsSL "$ACK_REPO/+archive/$ACK_COMMIT.tar.gz" -o "$GKI_ROOT/ack-$ACK_COMMIT.tar.gz" \
            || die "下载 ACK 源码失败：$ACK_REPO/+archive/$ACK_COMMIT.tar.gz"
        tar -xzf "$GKI_ROOT/ack-$ACK_COMMIT.tar.gz" -C "$KERNEL_SRC"
        git -C "$KERNEL_SRC" init -q
        git -C "$KERNEL_SRC" add -A
        git -C "$KERNEL_SRC" -c user.name=gki -c user.email=gki@localhost \
            commit -qm "ACK $ACK_COMMIT (archive)"
        rm -f "$GKI_ROOT/ack-$ACK_COMMIT.tar.gz"
    fi

    echo "$ACK_COMMIT" > "$marker"
    info "源码树就绪：$(git -C "$KERNEL_SRC" rev-parse --short HEAD 2>/dev/null || echo tar)"
}

auto_monolithic() {
    local defcfg="$KERNEL_SRC/arch/arm64/configs/gki_defconfig"
    [ -f "$defcfg" ] || die "找不到 $defcfg"
    info "自动单片化：gki_defconfig 里除 KUNIT/TEST 外全部 =m -> =y"
    python3 - "$defcfg" <<'PY'
import re
import sys

p = sys.argv[1]
out = []
for line in open(p).read().splitlines():
    if line.startswith("CONFIG_") and line.endswith("=m") and not re.search(r"KUNIT|TEST", line):
        out.append(line[:-2] + "=y")
    else:
        out.append(line)
open(p, "w").write("\n".join(out) + "\n")
PY
    git -C "$KERNEL_SRC" add -A
    git -C "$KERNEL_SRC" -c user.name=gki -c user.email=gki@localhost \
        commit -qm "auto: monolithic gki_defconfig"
}

apply_patches() {
    [ -d "$PATCH_DIR" ] || die "找不到补丁目录 $PATCH_DIR（脚本必须放在仓库根下的 scripts/）"

    local count
    count="$({ ls -1 "$PATCH_DIR"/*.patch 2>/dev/null || true; } | wc -l | tr -d ' ')"
    [ "$count" -gt 0 ] || die "$PATCH_DIR 下没有 *.patch"

    if [ -f "$KERNEL_SRC/.gki-patches-applied" ]; then
        info "补丁已应用（$KERNEL_SRC/.gki-patches-applied），跳过"
        return 0
    fi

    if [ "${NEW_BASE:-0}" = 1 ]; then
        info "新基线模式：只应用 0001 / 0002 / 0083 / 0084"
        local p
        for p in "$PATCH_DIR"/0001*.patch "$PATCH_DIR"/0002*.patch \
                 "$PATCH_DIR"/0083*.patch "$PATCH_DIR"/0084*.patch; do
            [ -f "$p" ] || continue
            if git -C "$KERNEL_SRC" -c user.name=gki -c user.email=gki@localhost am -3 "$p"; then
                info "OK   $(basename "$p")"
            else
                git -C "$KERNEL_SRC" am --abort 2>/dev/null || true
                case "$(basename "$p")" in
                    0083*) warn "$(basename "$p") 不适用，改为自动单片化"; auto_monolithic ;;
                    *)     warn "$(basename "$p") 不适用，跳过（配置项兜底）" ;;
                esac
            fi
        done
        touch "$KERNEL_SRC/.gki-patches-applied"
        return 0
    fi

    info "git am：$count 个补丁"
    if ! git -C "$KERNEL_SRC" -c user.name=gki -c user.email=gki@localhost \
            am -3 "$PATCH_DIR"/*.patch; then
        git -C "$KERNEL_SRC" am --abort 2>/dev/null || true
        die "补丁应用失败：确认 ACK_COMMIT 是否为 $ACK_COMMIT，或手动 git am -3 查看冲突"
    fi
    touch "$KERNEL_SRC/.gki-patches-applied"
}

# ---------------------------------------------------------------------------
# 2. 配置
# ---------------------------------------------------------------------------
prepare_make_common() {
    MAKE_COMMON=( -C "$KERNEL_SRC" O="$OUT_DIR" ARCH=arm64 LLVM=1 KCFLAGS=-D__ANDROID_COMMON_KERNEL__ )
    HOSTCFLAGS_EXTRA=()
    if [ -d "$GKI_ROOT/hosttools/root/usr/include" ]; then
        HOSTCFLAGS_EXTRA=( "HOSTCFLAGS=-I$GKI_ROOT/hosttools/root/usr/include" )
    fi
}

mk() {
    if [ "${#HOSTCFLAGS_EXTRA[@]}" -gt 0 ]; then
        make "${MAKE_COMMON[@]}" "${HOSTCFLAGS_EXTRA[@]}" "$@"
    else
        make "${MAKE_COMMON[@]}" "$@"
    fi
}

build_config() {
    log "配置内核（gki_defconfig + SukiSU 依赖项）"
    mk gki_defconfig >/dev/null

    local cfg="$OUT_DIR/.config"
    "$KERNEL_SRC/scripts/config" --file "$cfg" \
        -e KSU -e KPROBES -e KRETPROBES -e KALLSYMS -e KALLSYMS_ALL \
        -e FTRACE_SYSCALLS -e EXT4_FS -e SECURITY_SELINUX \
        -e KSM -e PSI -e MEMCG -e IKCONFIG

    # 版本串只由 CONFIG_LOCALVERSION 提供，避免 make LOCALVERSION 造成重复拼接
    "$KERNEL_SRC/scripts/config" --file "$cfg" --set-str LOCALVERSION "$LOCALVERSION"

    if [ "${NEW_BASE:-0}" = 1 ]; then
        "$KERNEL_SRC/scripts/config" --file "$cfg" -d LOCALVERSION_AUTO
    fi

    if [ "$SUSFS" = 1 ]; then
        "$KERNEL_SRC/scripts/config" --file "$cfg" \
            -e KSU_SUSFS -e KSU_SUSFS_INLINE_HOOK \
            -e KSU_SUSFS_SUS_PATH -e KSU_SUSFS_SUS_MOUNT -e KSU_SUSFS_SUS_KSTAT \
            -e KSU_SUSFS_SPOOF_UNAME -e KSU_SUSFS_ENABLE_LOG \
            -e KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS \
            -e KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
            -e KSU_SUSFS_OPEN_REDIRECT -e KSU_SUSFS_SUS_MAP \
            -e KSU_SUSFS_PRIORITY_UID_FILTER \
            -d KSU_HACK_ARM64_BRANCH_LINK -d KSU_TAMPER_SYSCALL_TABLE
    fi

    if [ "$FEATURES" -ge 1 ]; then
        "$KERNEL_SRC/scripts/config" --file "$cfg" \
            -e CRYPTO_LZ4K -e CRYPTO_LZ4KD \
            -e LZ4K_COMPRESS -e LZ4K_DECOMPRESS \
            -e LZ4KD_COMPRESS -e LZ4KD_DECOMPRESS \
            -e ZRAM -e ZSMALLOC -e ZRAM_DEF_COMP_LZ4KD \
            -e TCP_CONG_BBR3
    fi

    if [ "$FEATURES" -ge 2 ]; then
        if [ "${FEATURE_ADIOS4:-0}" = 1 ]; then
            # ADIOS4：编译内置但不设默认调度器（运行时 echo adios > .../scheduler 切换）
            "$KERNEL_SRC/scripts/config" --file "$cfg" \
                -e MQ_IOSCHED_ADIOS -d MQ_IOSCHED_DEFAULT_ADIOS
        else
            "$KERNEL_SRC/scripts/config" --file "$cfg" \
                -e MQ_IOSCHED_ADIOS -e MQ_IOSCHED_DEFAULT_ADIOS
        fi
        if [ "${FEATURE_BORE:-0}" = 1 ]; then
            "$KERNEL_SRC/scripts/config" --file "$cfg" -e SCHED_BORE
        else
            "$KERNEL_SRC/scripts/config" --file "$cfg" -d SCHED_BORE
        fi
    fi

    if [ "$FEATURES" -ge 3 ]; then
        # ZRAM 写回 + 多级压缩；网络队列；更多拥塞控制；F2FS 压缩算法
        "$KERNEL_SRC/scripts/config" --file "$cfg" \
            -e ZRAM_WRITEBACK -e ZRAM_MULTI_COMP \
            -e NET_SCH_CAKE -e NET_SCH_FQ -e NET_SCH_FQ_CODEL \
            -e TCP_CONG_BIC -e TCP_CONG_CDG -e TCP_CONG_DCTCP \
            -e TCP_CONG_HTCP -e TCP_CONG_VEGAS -e TCP_CONG_WESTWOOD \
            -e TCP_CONG_YEAH -e TCP_CONG_ILLINOIS \
            -e F2FS_FS_LZ4HC -e F2FS_FS_ZSTD \
            -e EROFS_FS -e EROFS_FS_ZIP -e EROFS_FS_ZIP_ZSTD -e ZSTD_DECOMPRESS

        if [ "${SKIP_THP:-0}" != 1 ]; then
            "$KERNEL_SRC/scripts/config" --file "$cfg" \
                -e TRANSPARENT_HUGEPAGE -e TRANSPARENT_HUGEPAGE_MADVISE \
                -e READ_ONLY_THP_FOR_FS -d TRANSPARENT_HUGEPAGE_ALWAYS
        fi
    fi

    if [ "$KPM" = 1 ]; then
        "$KERNEL_SRC/scripts/config" --file "$cfg" -e KPM
    else
        "$KERNEL_SRC/scripts/config" --file "$cfg" -d KPM
    fi

    if [ "$FEATURE_HMBIRD" = 1 ]; then
        "$KERNEL_SRC/scripts/config" --file "$cfg" -e HMBIRD_SCHED
    fi

    if [ "$FEATURE_ONYX_PUBLIC" = 1 ]; then
        [ "$USE_AFDO" = 1 ] || die "Onyx 公版必须使用 ACK AutoFDO profile"
        "$KERNEL_SRC/scripts/config" --file "$cfg" \
            -e AUTOFDO_CLANG -e LRU_GEN -e LRU_GEN_ENABLED \
            -e ONYX_PUBLIC_POLICY \
            -e TRANSPARENT_HUGEPAGE -d TRANSPARENT_HUGEPAGE_ALWAYS -e TRANSPARENT_HUGEPAGE_MADVISE \
            -d KSM -e ONYX_KSM_KABI_COMPAT \
            -e DAMON -e DAMON_PADDR -e DAMON_RECLAIM \
            -e F2FS_IOSTAT -e ONYX_EROFS_IOSTAT -d ZSWAP
    fi

    if ! command -v pahole >/dev/null 2>&1 && [ ! -x "$GKI_ROOT/kbt/linux-x86/bin/pahole" ]; then
        warn "没找到 pahole：关闭 CONFIG_DEBUG_INFO_BTF（不影响 KSU，只少了 BTF）"
        "$KERNEL_SRC/scripts/config" --file "$cfg" -d DEBUG_INFO_BTF
    fi

    if [[ ${MEMCOMP_LAB:-0} == 1 ]]; then
        "$KERNEL_SRC/scripts/config" --file "$cfg" \
            -e MEMCOMP -e MEMCOMP_DEBUG_STATS -e SWAP -d ZSWAP -e ZSMALLOC \
            -e CRYPTO_ZSTD -e ZPOOL -e ZSMALLOC_STAT --set-val ZSMALLOC_CHAIN_SIZE 16 \
            --set-str MEMCOMP_DEFAULT_COMPRESSOR zstd
    fi
    mk olddefconfig >/dev/null
}

check_config() {
    local cfg="$OUT_DIR/.config" bad=0 sym
    log "校验内核配置"
    for sym in CONFIG_KSU CONFIG_KPROBES CONFIG_KRETPROBES CONFIG_KALLSYMS \
               CONFIG_EXT4_FS CONFIG_FTRACE_SYSCALLS CONFIG_PSI; do
        if grep -q "^${sym}=y" "$cfg"; then
            info "OK   ${sym}=y"
        else
            warn "缺失 ${sym}=y"
            bad=1
        fi
    done
    if grep -q '^CONFIG_KSU=m' "$cfg"; then
        warn "CONFIG_KSU=m（本包要求内置 =y）"
        bad=1
    fi

    if [ "$SUSFS" = 1 ]; then
        local s
        for s in CONFIG_KSU_SUSFS CONFIG_KSU_SUSFS_INLINE_HOOK CONFIG_KSU_SUSFS_SUS_PATH; do
            if grep -q "^${s}=y" "$cfg"; then
                info "OK   ${s}=y"
            else
                warn "缺失 ${s}=y（SUSFS 未生效）"
                bad=1
            fi
        done
    fi

    if [ "$FEATURES" -ge 1 ]; then
        local f
        for f in CONFIG_CRYPTO_LZ4KD CONFIG_ZRAM CONFIG_TCP_CONG_BBR3; do
            if grep -q "^${f}=y" "$cfg"; then
                info "OK   ${f}=y"
            else
                warn "缺失 ${f}=y（功能增强未生效）"
                bad=1
            fi
        done
    fi

    if [ "$FEATURES" -ge 2 ]; then
        local s2
        for s2 in CONFIG_SCHED_BORE CONFIG_MQ_IOSCHED_ADIOS; do
            if [ "$s2" = CONFIG_SCHED_BORE ] && [ "${FEATURE_BORE:-0}" != 1 ]; then
                continue
            fi
            if [ "$s2" = CONFIG_MQ_IOSCHED_ADIOS ] && [ "${FEATURE_ADIOS:-1}" != 1 ]; then
                continue
            fi
            if grep -q "^${s2}=y" "$cfg"; then
                info "OK   ${s2}=y"
            else
                warn "缺失 ${s2}=y（调度器未生效）"
                bad=1
            fi
        done
    fi

    if [ "$FEATURES" -ge 3 ]; then
        local s3
        for s3 in ZRAM_WRITEBACK ZRAM_MULTI_COMP NET_SCH_CAKE NET_SCH_FQ NET_SCH_FQ_CODEL \
                  TCP_CONG_BIC TCP_CONG_CDG TCP_CONG_DCTCP TCP_CONG_HTCP TCP_CONG_VEGAS \
                  TCP_CONG_WESTWOOD TCP_CONG_YEAH TCP_CONG_ILLINOIS F2FS_FS_LZ4HC F2FS_FS_ZSTD \
                  EROFS_FS EROFS_FS_ZIP EROFS_FS_ZIP_ZSTD ZSTD_DECOMPRESS; do
            if grep -Fxq "CONFIG_${s3}=y" "$cfg"; then
                info "OK   CONFIG_${s3}=y"
            else
                warn "缺失 CONFIG_${s3}=y（增强未生效）"
                bad=1
            fi
        done
    fi

    [ "$bad" = 0 ] || die "内核配置不满足 SukiSU-Nova 要求（见上）"

    if [ "$FEATURE_HMBIRD" = 1 ]; then
        grep -Fxq 'CONFIG_HMBIRD_SCHED=y' "$cfg" || die "风驰 Kconfig 依赖不满足"
        grep -Fxq 'CONFIG_MODVERSIONS=y' "$cfg" || die "缺少模块 CRC"
    fi
    if [ "$FEATURE_ONYX_PUBLIC" = 1 ]; then
        python3 "$REPO_ROOT/bore/verify-onyx-public-config.py" "$cfg"
    else
        grep -Fxq 'CONFIG_KSM=y' "$cfg" || die "原版构建要求 KSM=y"
    fi

    if [[ ${MEMCOMP_LAB:-0} == 1 ]]; then
        local opt
        for opt in MEMCOMP=y MEMCOMP_DEBUG_STATS=y 'MEMCOMP_DEFAULT_COMPRESSOR="zstd"' \
                   ZSMALLOC_CHAIN_SIZE=16 CRYPTO_ZSTD=y ZRAM=y SWAP=y; do
            grep -Fxq "CONFIG_$opt" "$cfg" || die "Memcomp requires CONFIG_$opt"
        done
        grep -Fxq '# CONFIG_ZSWAP is not set' "$cfg" || die "Memcomp requires ZSWAP=n"
    fi
    info "CONFIG_LOCALVERSION=$(grep '^CONFIG_LOCALVERSION=' "$cfg" | cut -d'"' -f2)"
}

# ---------------------------------------------------------------------------
# 3. 编译
# ---------------------------------------------------------------------------
build_image() {
    local afdo="$KERNEL_SRC/android/gki/aarch64/afdo/kernel.afdo"
    local t0=$SECONDS

    if [ "$FEATURE_ONYX_PUBLIC" = 1 ]; then
        printf '%s  %s\n' 2aa4fc6ef2ff1b886e646ed29fb53a524b77b9ed74ff862bed880a1832ff7d3f "$afdo" \
            | sha256sum -c - || die "ACK AutoFDO profile 缺失或校验失败"
    fi
    if [ "$USE_AFDO" = 1 ] && [ -f "$afdo" ]; then
        info "AutoFDO: $afdo"
        log "编译 Image（-j$JOBS，ThinLTO + AutoFDO）"
        if [[ ${MEMCOMP_LAB:-0} == 1 ]]; then
            mk -k -j"$JOBS" CLANG_AUTOFDO_PROFILE="$afdo" LOCALVERSION= \
                mm/memcomp.o mm/vmscan.o mm/shmem.o mm/rmap.o mm/memory.o mm/swapfile.o \
                mm/migrate.o mm/huge_memory.o mm/swap_state.o mm/madvise.o mm/mincore.o fs/proc/task_mmu.o
        fi
        mk -j"$JOBS" CLANG_AUTOFDO_PROFILE="$afdo" LOCALVERSION= Image
    else
        if [ "$USE_AFDO" = 1 ]; then
            warn "未找到 AFDO profile，本次不启用 AutoFDO"
        else
            info "AutoFDO 已关闭（--no-afdo）"
        fi
        log "编译 Image（-j$JOBS）"
        mk -j"$JOBS" LOCALVERSION= Image
    fi

    info "编译完成，用时 $((SECONDS - t0))s"
}

# ---------------------------------------------------------------------------
# 4. 校验
# ---------------------------------------------------------------------------
verify_image() {
    local img="$1"
    [ -s "$img" ] || die "Image 不存在或为空：$img"

    KERNEL_RELEASE="$(cat "$OUT_DIR/include/config/kernel.release" 2>/dev/null || true)"
    [ -n "$KERNEL_RELEASE" ] || KERNEL_RELEASE="$(detect_release "$img")"

    log "校验 Image"
    info "文件：$img（$(du -h "$img" | cut -f1)）"
    info "kernel release：$KERNEL_RELEASE"
    info "$(strings -a "$img" | grep -m1 'Linux version' || true)"

    if strings -a "$img" | grep -q 'CONFIG_KSU=y'; then
        info "IKCONFIG：Image 内含 CONFIG_KSU=y"
    else
        warn "Image 里没搜到 CONFIG_KSU=y（IKCONFIG 可能没嵌入），继续检查符号"
    fi

    if [ "$SUSFS" = 1 ]; then
        if strings -a "$img" | grep -qi 'susfs'; then
            info "SUSFS：Image 内含 susfs 字符串"
        else
            warn "Image 里没搜到 susfs 字符串，SUSFS 可能没编进去"
        fi
    fi

    if [ "$FEATURES" -ge 1 ]; then
        if strings -a "$img" | grep -qi 'lz4kd' && strings -a "$img" | grep -qi 'bbr3'; then
            info "FEATURES：Image 内含 lz4kd / bbr3"
        else
            warn "Image 里没同时搜到 lz4kd / bbr3，增强可能没编进去"
        fi
    fi

    if [ "$FEATURES" -ge 2 ] && [ "${FEATURE_BORE:-0}" = 1 ]; then
        if strings -a "$img" | grep -x 'sched_bore' >/dev/null; then
            info "BORE：Image 内含 sched_bore 开关"
        else
            die "Image 缺少 sched_bore 开关"
        fi
    fi

    if [ "${FEATURE_ADIOS4:-0}" = 1 ]; then
        if strings -a "$img" | grep -Fx '4.0.0-rc1' >/dev/null; then
            info "ADIOS4：Image 内含 ADIOS 4.0.0-rc1"
        else
            die "Image 缺少 ADIOS4 版本串"
        fi
    fi

    if [ -f "$OUT_DIR/vmlinux" ] && command -v nm >/dev/null 2>&1; then
        local n
        n="$(nm "$OUT_DIR/vmlinux" 2>/dev/null | grep -c ' ksu_' || true)"
        info "vmlinux 中 ksu_* 符号：$n"
        [ "$n" -gt 0 ] || die "vmlinux 中没有 ksu_* 符号：SukiSU 没有被编进内核"
    fi

    IMAGE_PATH="$img"
}

# ---------------------------------------------------------------------------
# 5. 打包
# ---------------------------------------------------------------------------
pack() {
    local rel="${KERNEL_RELEASE:-$(detect_release "$IMAGE_PATH")}"
    log "打包 AnyKernel3"
    KERNEL_RELEASE="$rel" KSU_REF="$KSU_REF" KSU_KPM="$KPM" KSU_SUSFS="$SUSFS" \
        bash "$REPO_ROOT/scripts/pack-ak3.sh" "$IMAGE_PATH" "$DIST_DIR"
}

# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------
if [ -n "$IMAGE_ONLY" ]; then
    [ -f "$IMAGE_ONLY" ] || die "找不到 --image 指定的文件：$IMAGE_ONLY"
    IMAGE_PATH="$IMAGE_ONLY"
    KERNEL_RELEASE="$(detect_release "$IMAGE_PATH")"
    log "仅打包模式（不编译）"
    pack
    exit 0
fi

[ -f "$REPO_ROOT/ak3/anykernel.sh" ] || die "缺 $REPO_ROOT/ak3/anykernel.sh（把本工具包的 ak3/ 一起复制到仓库根目录）"

log "GKI 6.6.165 + SukiSU-Nova -> AnyKernel3"
info "ACK      : $ACK_REPO @ $ACK_COMMIT"
info "KSU      : $KSU_REF（KPM=$KPM, SUSFS=$SUSFS, FEATURES=$FEATURES, ADIOS4=${FEATURE_ADIOS4:-0}）"
info "BORE     : FEATURE_BORE=${FEATURE_BORE:-0} 默认值=${BORE_DEFAULT:-0}"
info "LOCALVER : $LOCALVERSION"
info "源码树   : $KERNEL_SRC"
info "输出     : $OUT_DIR"

if [ "$CLEAN" = 1 ]; then
    log "--clean：删除 $KERNEL_SRC 与 $OUT_DIR"
    rm -rf "$KERNEL_SRC" "$OUT_DIR"
fi

setup_toolchain
fetch_ack
apply_patches

log "集成 SukiSU-Nova（$KSU_REF, SUSFS=$SUSFS, FEATURES=$FEATURES）"
KERNEL_DIR="$KERNEL_SRC" KSU_REF="$KSU_REF" KPM="$KPM" SUSFS="$SUSFS" FEATURES="$FEATURES" \
    bash "$REPO_ROOT/scripts/integrate-sukisu.sh"

if [ "${FEATURES}" -ge 3 ]; then
    erofs_patch="$REPO_ROOT/bore/erofs-zstd-6.6.patch"
    log "应用 EROFS Zstandard 回补"
    git -C "$KERNEL_SRC" apply --check "$erofs_patch"
    git -C "$KERNEL_SRC" apply "$erofs_patch"
fi

if [ -n "${COMMON_SOURCE_MANIFEST:-}" ]; then
    python3 "$REPO_ROOT/bore/source-manifest.py" "$KERNEL_SRC" > "$COMMON_SOURCE_MANIFEST"
    if [ "$FEATURE_HMBIRD" = 1 ]; then
        printf '%s  %s\n' 338a53b391ac0f2cd35d8e88a88fd205fd1bebadf551d44754d3f50560263a99 \
            "$COMMON_SOURCE_MANIFEST" | sha256sum -c - \
            || die "BORE 和风驰应用前的源码与已记录的功能集成清单不一致"
    fi
fi
if [[ -n ${ACK_UPDATE:-} ]]; then
    log "Integrating ACK $ACK_COMMIT..$ACK_UPDATE"
    git -C "$KERNEL_SRC" fetch --depth=1 "$ACK_REPO" "$ACK_COMMIT" "$ACK_UPDATE"
    git -C "$KERNEL_SRC" diff --binary --full-index --no-renames "$ACK_COMMIT" "$ACK_UPDATE" > "$GKI_ROOT/ack-update.patch"
    git -C "$KERNEL_SRC" add -u
    git -C "$KERNEL_SRC" apply --3way --index "$GKI_ROOT/ack-update.patch"
    grep -Fxq 'SUBLEVEL = 165' "$KERNEL_SRC/Makefile"
fi
if [[ ${FEATURE_ONYX_PUBLIC:-0} == 1 && -n ${ACK_UPDATE:-} ]]; then
    [[ "$ACK_UPDATE" == 212c9ae8e217ddecb897bcd3d994c564b3103e97 ]] \
        || die "The Onyx KMI patch is pinned to ACK_UPDATE=212c9ae8e217ddecb897bcd3d994c564b3103e97"
    kmi_patch="$REPO_ROOT/bore/onyx-6.6.165-kmi.patch"
    log "Applying Onyx 6.6.165 KMI compatibility patch"
    git -C "$KERNEL_SRC" apply --check --whitespace=error "$kmi_patch"
    git -C "$KERNEL_SRC" apply --whitespace=error "$kmi_patch"
fi
if [ "${FEATURE_BORE:-0}" = 1 ]; then
    bore_patch="${BORE_PATCH:-$REPO_ROOT/bore/android15-6.6-bore.patch}"
    if [ "${BORE_DEFAULT:-0}" = 1 ]; then
        log "应用 Android 6.6 BORE 补丁（默认开启）"
    else
        log "应用 Android 6.6 BORE 补丁（默认关闭）"
    fi
    git -C "$KERNEL_SRC" apply --check "$bore_patch"
    git -C "$KERNEL_SRC" apply "$bore_patch"
    bore_fair="$KERNEL_SRC/kernel/sched/fair.c"
    case "${BORE_DEFAULT:-0}" in
        0|1) ;;
        *) die "BORE_DEFAULT 必须为 0 或 1" ;;
    esac
    if grep -Eq '^bool __read_mostly sched_bore[[:blank:]]+= [01];$' "$bore_fair"; then
        sed -Ei "s/^(bool __read_mostly sched_bore[[:blank:]]+= )[01];$/\1${BORE_DEFAULT:-0};/" "$bore_fair"
        grep -Eq "^bool __read_mostly sched_bore[[:blank:]]+= ${BORE_DEFAULT:-0};$" "$bore_fair" \
            || die "BORE 默认值改写失败"
    elif [ "${BORE_DEFAULT:-0}" = 1 ]; then
        sed -i 's/^static int __read_mostly sched_bore;$/static int __read_mostly sched_bore = 1;/' "$bore_fair"
        grep -Fxq 'static int __read_mostly sched_bore = 1;' "$bore_fair" \
            || die "BORE 默认值改写失败：fair.c 里没找到 sched_bore 定义"
    fi
    info "BORE 默认值 = ${BORE_DEFAULT:-0}"
fi

if [ "$FEATURE_HMBIRD" = 1 ]; then
    for hmbird_patch in onyx-hmbird-heartbeat-bore411.patch onyx-hmbird-stability.patch \
                       onyx-hmbird-disable-diag.patch onyx-hmbird-walt-drain.patch; do
        log "应用 $hmbird_patch"
        git -C "$KERNEL_SRC" apply --check --whitespace=error "$REPO_ROOT/bore/$hmbird_patch"
        git -C "$KERNEL_SRC" apply --whitespace=error "$REPO_ROOT/bore/$hmbird_patch"
    done
fi
if [ "$FEATURE_ONYX_PUBLIC" = 1 ]; then
    for public_patch in onyx-hmbird-recovery.patch onyx-no-ksm-kabi.patch \
                        onyx-erofs-iostat.patch onyx-public-policy.patch; do
        log "应用 $public_patch"
        git -C "$KERNEL_SRC" apply --check --whitespace=error "$REPO_ROOT/bore/$public_patch"
        git -C "$KERNEL_SRC" apply --whitespace=error "$REPO_ROOT/bore/$public_patch"
    done
    if [[ -n ${ACK_UPDATE:-} ]]; then
        watchdog_patch="$REPO_ROOT/bore/onyx-hmbird-watchdog.patch"
        log "Applying Onyx 6.6.165 HMBIRD queue fix"
        git -C "$KERNEL_SRC" apply --check --whitespace=error "$watchdog_patch"
        git -C "$KERNEL_SRC" apply --whitespace=error "$watchdog_patch"
    fi
fi

if [[ ${MEMCOMP_LAB:-0} == 1 ]]; then
    [[ $FEATURE_ONYX_PUBLIC == 1 && ${ACK_UPDATE:-} == 212c9ae8e217ddecb897bcd3d994c564b3103e97 ]] || die "Memcomp requires Onyx public 6.6.165"
    REPO_ROOT="$REPO_ROOT" KERNEL_SRC="$KERNEL_SRC" bash "$REPO_ROOT/bore/install-memcomp-lab.sh"
fi
prepare_make_common
build_config
check_config
build_image
verify_image "$OUT_DIR/arch/arm64/boot/Image"
pack

log "全部完成"
info "产物目录：$DIST_DIR"
