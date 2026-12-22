#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0
set -euo pipefail
root="$PWD"
export PATH="/usr/lib/llvm-18/bin:$PATH"
ack=212c9ae8e217ddecb897bcd3d994c564b3103e97
mkdir common
git -C common init -q
git -C common fetch --depth=1 https://android.googlesource.com/kernel/common "$ack"
git -C common checkout --detach FETCH_HEAD
test "$(git -C common rev-parse HEAD)" = "$ack"
# Reproduce the Kconfig and Makefile context, leaving the Onyx features off.
for patch in onyx-no-ksm-kabi.patch onyx-public-policy.patch; do
    git -C common apply --include=mm/Kconfig --include=mm/Makefile "$root/bore/$patch"
done
REPO_ROOT="$root" KERNEL_SRC="$root/common" bash bore/install-memcomp-lab.sh
LZ4K_RAW=https://raw.githubusercontent.com/SukiSU-Nova/SukiSU_patch/4ee085a39e3c95e44c9cac7af040e83bf926e6fa/other/zram \
    FEATURES=1 FEATURE_BBR3=0 bash bore/features-adios4-ack.sh "$root/common"
cd common
cat > memcomp.config <<'EOF'
CONFIG_KUNIT=y
CONFIG_KUNIT_DEFAULT_ENABLED=y
CONFIG_MEMCOMP_KUNIT_TEST=y
CONFIG_MEMCOMP=y
CONFIG_MEMCOMP_DEBUG_STATS=y
CONFIG_CRYPTO=y
CONFIG_CRYPTO_ZSTD=y
CONFIG_SWAP=y
CONFIG_ZSMALLOC=y
CONFIG_ZSMALLOC_CHAIN_SIZE=16
CONFIG_CGROUPS=y
CONFIG_MEMCG=y
CONFIG_SHMEM=y
CONFIG_TMPFS=y
CONFIG_TRANSPARENT_HUGEPAGE=y
CONFIG_USERFAULTFD=y
CONFIG_SYSFS=y
CONFIG_PROC_FS=y
CONFIG_PRINTK=y
CONFIG_TTY=y
CONFIG_BLK_DEV_INITRD=y
CONFIG_ZRAM=y
CONFIG_LRU_GEN=y
CONFIG_LRU_GEN_ENABLED=y
CONFIG_CRYPTO_LZ4KD=y
CONFIG_LZ4KD_COMPRESS=y
CONFIG_LZ4KD_DECOMPRESS=y
CONFIG_ZRAM_DEF_COMP_LZ4KD=y
CONFIG_ZRAM_MULTI_COMP=y
CONFIG_ZRAM_WRITEBACK=y
CONFIG_TRANSPARENT_HUGEPAGE_MADVISE=y
EOF
python3 tools/testing/kunit/kunit.py run --arch=arm64 --make_options=LLVM=1 \
    --jobs="$(nproc)" --timeout=180 --kunitconfig=memcomp.config 'memcomp-*' \
    2>&1 | tee "$root/memcomp-kunit.log"
for suite in memcomp-format memcomp-zero; do
    grep -Eq "ok [0-9]+ (- )?$suite" .kunit/test.log
done

# Exercise the same test kernel again with a disposable userspace.
mkdir -p ramfs/{dev,proc,sys,tmp}
aarch64-linux-gnu-gcc -Werror -Wall -O2 -static -o ramfs/init "$root/bore/memcomp-smoke.c"
(cd ramfs && find . -print0 | cpio -o -0 -H newc) > smoke.cpio
timeout 180 qemu-system-aarch64 -nodefaults -m 1024 -smp 2 -machine virt -cpu max \
    -kernel .kunit/arch/arm64/boot/Image.gz -initrd smoke.cpio \
    -append 'kunit.enable=0 console=ttyAMA0 panic=1 panic_on_warn=1 memcomp_smoke_guest=1' \
    -no-reboot -nographic -serial stdio 2>&1 | tee "$root/memcomp-smoke.log"
grep -Fq 'MEMCOMP_SMOKE_PASS' "$root/memcomp-smoke.log"
if grep -Eq 'WARNING:|BUG:|Kernel panic|Oops:' "$root/memcomp-smoke.log"; then exit 1; fi
