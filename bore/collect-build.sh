#!/usr/bin/env bash
set -euxo pipefail

: "${VARIANT:?Set VARIANT to nobore, bore-default-off, bore-default-on or adios4}"
: "${ACK_COMMIT:?Set ACK_COMMIT}"
: "${GKI_ROOT:?Set GKI_ROOT}"
out=${OUT_DIR:-$GKI_ROOT/out}
src=${KERNEL_SRC:-$GKI_ROOT/common}
dist=${DIST_DIR:-dist}
image=$out/arch/arm64/boot/Image
mkdir -p evidence

shopt -s nullglob
packages=("$dist"/AK3_*.zip)
[[ ${#packages[@]} == 1 ]] || { echo 'Expected exactly one AK3 zip' >&2; exit 1; }
if [[ $VARIANT == adios4 ]]; then
    package=evidence/AK3_GKI_6.6.163-adios4.zip
else
    package=evidence/AK3_GKI_6.6.163-plus-nothp-${VARIANT}.zip
fi
cp -- "${packages[0]}" "$package"
cp -- "$image" evidence/Image
cp -- "$out/.config" evidence/kernel.config
cp -- "$out/include/config/kernel.release" evidence/kernel.release
readelf -h "$out/vmlinux" > evidence/vmlinux-header.txt
grep -Eq 'Machine:[[:space:]]+AArch64' evidence/vmlinux-header.txt
xz -T2 -3 -c "$out/vmlinux" > evidence/vmlinux.xz
symvers_files=()
for symvers in Module.symvers vmlinux.symvers; do
    if [[ -s "$out/$symvers" ]]; then
        cp -- "$out/$symvers" "evidence/$symvers"
        symvers_files+=("$symvers")
    fi
done

[[ $(<"$src/.gki-base-commit") == "$ACK_COMMIT" ]]
if [[ $VARIANT == bore-default-off ]]; then
    grep -Fxq 'CONFIG_SCHED_BORE=y' evidence/kernel.config
    grep -Fxq 'static int __read_mostly sched_bore;' "$src/kernel/sched/fair.c"
elif [[ $VARIANT == bore-default-on ]]; then
    grep -Fxq 'CONFIG_SCHED_BORE=y' evidence/kernel.config
    grep -Fxq 'static int __read_mostly sched_bore = 1;' "$src/kernel/sched/fair.c"
elif [[ $VARIANT == nobore ]]; then
    if grep -Fxq 'CONFIG_SCHED_BORE=y' evidence/kernel.config; then
        echo 'CONFIG_SCHED_BORE unexpectedly enabled in nobore build' >&2
        exit 1
    fi
elif [[ $VARIANT == adios4 ]]; then
    grep -Fxq 'CONFIG_MQ_IOSCHED_ADIOS=y' evidence/kernel.config
    grep -Eq '^# CONFIG_MQ_IOSCHED_DEFAULT_ADIOS is not set' evidence/kernel.config
    if grep -Fxq 'CONFIG_SCHED_BORE=y' evidence/kernel.config; then
        echo 'CONFIG_SCHED_BORE unexpectedly enabled in adios4 build' >&2
        exit 1
    fi
    strings -a "$image" | grep -q 'ADIOS 4.0.0-rc1' || { echo 'ADIOS4 version string missing' >&2; exit 1; }
else
    exit 2
fi
for config in ARM64 ARM64_4K_PAGES ANDROID_KABI_RESERVE KSU KSU_SUSFS MQ_IOSCHED_ADIOS CRYPTO_LZ4KD TCP_CONG_BBR3 KSM; do
    grep -Fx "CONFIG_$config=y" evidence/kernel.config
done
python3 - "$package" "$VARIANT" <<'PY'
import gzip
import re
import sys
from pathlib import Path
from zipfile import ZipFile

image = Path('evidence/Image').read_bytes()
release = Path('evidence/kernel.release').read_bytes().strip()
assert image[56:60] == b'ARM\x64', 'Invalid arm64 Image header'
assert release.startswith(b'6.6.163-'), release
assert b'Linux version ' + release + b' ' in image, 'Kernel release mismatch'
bore_expected = sys.argv[2] in ('bore-default-off', 'bore-default-on')
assert (b'\0sched_bore\0' in image) == bore_expected, 'Unexpected BORE sysctl'
start = image.index(b'IKCFG_ST') + len(b'IKCFG_ST')
end = image.index(b'IKCFG_ED', start)
embedded = gzip.decompress(image[start:end])
config = Path('evidence/kernel.config').read_bytes()
option = re.compile(rb'^(?:CONFIG_[A-Z0-9_]+=.*|# CONFIG_[A-Z0-9_]+ is not set)$', re.M)
assert set(option.findall(embedded)) == set(option.findall(config)), 'Embedded config differs from build config'
with ZipFile(sys.argv[1]) as package:
    assert package.testzip() is None, 'Corrupted AK3 package'
    assert package.read('Image') == image, 'AK3 Image differs from build output'
    for name in ('anykernel.sh', 'tools/magiskboot', 'META-INF/com/google/android/update-binary'):
        assert package.getinfo(name).external_attr >> 16 & 0o111, f'{name} lacks executable permissions'
PY
{
    printf 'ACK_COMMIT=%s\n' "$ACK_COMMIT"
    printf 'KSU_REF=%s\nSUSFS_REF=%s\nLZ4K_RAW=%s\nBBR3_PATCH_URL=%s\nADIOS_PATCH_URL=%s\n' \
        "$KSU_REF" "$SUSFS_REF" "$LZ4K_RAW" "$BBR3_PATCH_URL" "$ADIOS_PATCH_URL"
    git -C "$src" log --format='Applied ACK commit or patch: %s'
    printf 'FEATURES=%s\nFEATURE_ADIOS4=%s\nUSE_AFDO=%s\nLOCALVERSION=%s\n' "$FEATURES" "${FEATURE_ADIOS4:-0}" "$USE_AFDO" "$LOCALVERSION"
    if ! compiler="$(grep -E '^#define[[:blank:]]+LINUX_COMPILER[[:blank:]]+' "$out/include/generated/compile.h")"; then
        echo 'compile.h does not contain LINUX_COMPILER' >&2
        exit 1
    fi
    printf '%s\n' "$compiler"
    sha256sum gki-sukisu-ak3-overlay.zip bore/android15-6.6-bore.patch patches/{0001,0002,0083,0084}*.patch
    printf 'REPO_COMMIT=%s\n' "$(git rev-parse HEAD)"
    sha256sum bore/features.sh bore/build-sukisu-ak3.sh bore/integrate-sukisu.sh bore/collect-build.sh bore/source-manifest.py
    if [[ $FEATURES == 3 ]]; then
        sha256sum bore/erofs-zstd-6.6.patch
    fi
    if [[ ${FEATURE_ADIOS4:-0} == 1 ]]; then
        sha256sum bore/adios4-6.6.patch
    fi
    /usr/lib/llvm-18/bin/clang --version
    /usr/lib/llvm-18/bin/ld.lld --version
    pahole --version
} > evidence/provenance.txt
(
    cd evidence
    sha256sum "${package##*/}" Image vmlinux.xz vmlinux-header.txt kernel.config kernel.release build.log provenance.txt common-source.txt "${symvers_files[@]}" > SHA256SUMS
    sha256sum -c SHA256SUMS
)
if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    printf '### %s\n\n' "$VARIANT" >> "$GITHUB_STEP_SUMMARY"
    printf '```\n' >> "$GITHUB_STEP_SUMMARY"
    cat evidence/SHA256SUMS >> "$GITHUB_STEP_SUMMARY"
    printf '```\n' >> "$GITHUB_STEP_SUMMARY"
fi
